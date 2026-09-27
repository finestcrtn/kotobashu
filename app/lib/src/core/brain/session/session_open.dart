import '../brain.dart';
import '../../storage/app_storage.dart';
import 'session_store.dart';

/// Opening a stored session so the model can be given it.
///
/// The transcript on disk is only half the story: it is what the user scrolls
/// through, and it is NOT what the LLM sees. These two functions are the seam
/// where a saved conversation becomes the brain's live context — the step whose
/// absence made every reopened session behave like a first message.
///
/// They are free functions on purpose: both the app (which has to run this from
/// a widget's boot) and the tests (which cannot — a widget's own real I/O never
/// completes inside `testWidgets`' fake-async zone, verified with a minimal
/// probe) call exactly the same code path.

/// Loads session [id]'s transcript into [brain]. Replaces whatever context the
/// brain was holding, so this is the single call for both "open this session"
/// and "switch to this session".
///
/// The history is loaded verbatim; compaction still runs before the next
/// request, so an over-long restored conversation is trimmed then. The transcript
/// therefore stays the single source of truth and nothing is lost by resuming.
Future<SessionStore> openSessionInto({
  required AppStorage storage,
  required String id,
  required Brain brain,
}) async {
  final store = SessionStore(storage, id);
  await store.load();
  brain.restoreContext(store.contextMessages);
  return store;
}

/// Opens the most recently written session — where the user left off. Returns
/// null on a first run, meaning "start a new session".
///
/// A launch that hard-codes an id is the bug this replaces: it either opened
/// the wrong conversation or none at all, and because the store was never
/// loaded the first append then rewrote that transcript from scratch.
Future<SessionStore?> openLatestSession({
  required AppStorage storage,
  required Brain brain,
}) async {
  final id = await storage.latestSessionId();
  if (id == null) return null;
  return openSessionInto(storage: storage, id: id, brain: brain);
}
