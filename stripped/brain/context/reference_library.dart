/// Stub — reference library for future use.
class ReferenceFile {
  const ReferenceFile({required this.name, required this.file, required this.description});
  final String name;
  final String file;
  final String description;
  List<String> get triggers => [];
  bool get persistent => false;
  bool get roleplay => false;
  bool get enabled => true;
  String get body => '';
}

class ReferenceLibrary {
  List<ReferenceFile> get files => [];
  List<ReferenceFile> get roleplayFiles => [];
  String persistentBlocks() => '';
  String availableBlock() => '';
  Future<void> discover(String directory) async {}
  Future<String> preloadFor(String text) async => '';
  ReferenceFile? randomRoleplay({String? excludeName}) => null;
  Future<String> roleplayBlock(ReferenceFile scene) async => '';
}
