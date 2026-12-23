import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // TextTutor's external HTTP requests (YouTube transcripts, oEmbed, web
    // imports) go through URLSession so they honour ALL macOS system network
    // settings: HTTP/HTTPS/SOCKS proxies, PAC scripts and VPN tunnels. Dart's
    // HttpClient defaults to DIRECT and ignores SystemConfiguration, which
    // made YouTube imports fail while WKWebView worked.
    let systemHttp = FlutterMethodChannel(
      name: "com.kotoba.kotoba/system_http",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    systemHttp.setMethodCallHandler { call, result in
      guard call.method == "request",
            let args = call.arguments as? [String: Any],
            let urlString = args["url"] as? String,
            let url = URL(string: urlString) else {
        result(FlutterMethodNotImplemented)
        return
      }
      var request = URLRequest(url: url)
      request.httpMethod = (args["method"] as? String)?.uppercased() ?? "GET"
      request.timeoutInterval = 30
      if let headers = args["headers"] as? [String: String] {
        for (key, value) in headers {
          request.setValue(value, forHTTPHeaderField: key)
        }
      }
      if let body = args["body"] as? String {
        request.httpBody = body.data(using: .utf8)
      }
      let task = URLSession.shared.dataTask(with: request) { data, response, error in
        if let error = error {
          result(FlutterError(code: "HTTP_ERROR", message: error.localizedDescription, details: nil))
          return
        }
        let httpResponse = response as? HTTPURLResponse
        let headers = (httpResponse?.allHeaderFields as? [String: Any])?
          .reduce(into: [String: String]()) { acc, entry in
            if let value = entry.value as? String { acc[entry.key] = value }
          } ?? [:]
        result([
          "statusCode": httpResponse?.statusCode ?? 0,
          "body": (data ?? Data()).base64EncodedString(),
          "headers": headers,
        ])
      }
      task.resume()
    }

    super.awakeFromNib()
  }
}
