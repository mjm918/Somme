import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../src/rust/api/app.dart' as api;
import '../../src/rust/api/data.dart' as data;
import '../../src/rust/api/git.dart' as git;
import '../../src/rust/api/github.dart' as gh;
import '../git/diff_list.dart';

export '../../src/rust/api/github.dart' show GhKind, GhRepo;

String repoName(gh.GhRepo repo) => '${repo.owner}/${repo.name}';

/// What went wrong, in words. Null when it was only that GitHub's access
/// is gone, which [off] tells.
String _say(Object error) => error is api.ApiError ? error.message : '$error';

bool _off(Object error) => error is api.ApiError && error.kind == 'github_off';

/// What the app knows about GitHub as a whole: whether it may ask, and how
/// many pull requests and issues each repository has open.
class GitHubHub extends ChangeNotifier {
  /// How old the numbers may get before GitHub is asked again.
  static const _fresh = Duration(seconds: 120);

  /// Whether GitHub gave Somme access. Null until that was looked up.
  bool? ready;

  /// A test stands in for GitHub, so nobody has to be signed in.
  bool fake = false;

  /// Who a test's stand-in says is signed in.
  static const fakeLogin = 'octocat';

  final Map<gh.GhRepo, (gh.GhSummary?, DateTime)> _known = {};
  final Set<gh.GhRepo> _asking = {};
  Future<bool>? _looking;

  /// Reads once whether there is access. This can ask the keychain.
  Future<bool> look() => _looking ??= gh.githubReady().then(
    (has) {
      ready = has;
      notifyListeners();
      return has;
    },
    onError: (Object _) {
      // The keychain did not answer, which does not mean signed out. The
      // list says what is wrong, and the next look asks the keychain again.
      _looking = null;
      ready = true;
      notifyListeners();
      return true;
    },
  );

  /// Points the app at a stand-in for GitHub on this computer. Tests only.
  Future<void> useFake(String base) async {
    await gh.githubUseFake(base: base);
    fake = true;
    connected();
  }

  /// GitHub gave access just now: everything is asked anew.
  void connected() {
    ready = true;
    _looking = Future.value(true);
    _known.clear();
    notifyListeners();
  }

  /// GitHub took the access back.
  void dropped() {
    if (ready == false) return;
    ready = false;
    _looking = Future.value(false);
    notifyListeners();
  }

  gh.GhSummary? summary(gh.GhRepo repo) => _known[repo]?.$1;

  /// Where `repo` is on GitHub now, when that is known. A moved or renamed
  /// repository must be asked for by its new name.
  gh.GhRepo? real(gh.GhRepo repo) => summary(repo)?.repo;

  /// Keeps what a panel learned.
  void learned(gh.GhRepo repo, gh.GhSummary summary) {
    _known[repo] = (summary, DateTime.now());
    notifyListeners();
  }

  /// Asks GitHub about `repo` when nothing is known yet, what is known is
  /// old, or the user asked.
  Future<void> refresh(gh.GhRepo repo, {bool now = false}) async {
    final known = _known[repo];
    if (!now && known != null && DateTime.now().difference(known.$2) < _fresh) return;
    if (_asking.contains(repo) || !await look()) return;
    if (!_asking.add(repo)) return;
    try {
      _known[repo] = (await gh.githubSummary(repo: repo), DateTime.now());
    } on Object catch (e) {
      if (_off(e)) dropped();
      // The last numbers keep showing. GitHub is asked again later.
      _known[repo] = (_known[repo]?.$1, DateTime.now());
    } finally {
      _asking.remove(repo);
    }
    notifyListeners();
  }
}

final github = GitHubHub();

/// The pull requests or issues of a repository, beside the terminals.
class GitHubPanelModel extends ChangeNotifier {
  GitHubPanelModel(this.repo, this.kind) {
    github.addListener(_followCounts);
    _start();
  }

  /// The repository as the folder's git remote names it.
  gh.GhRepo repo;
  gh.GhKind kind;

  /// Open ones show, not closed ones.
  bool open = true;

  /// GitHub search text, like `label:bug`.
  String filter = '';
  gh.GhPage? page;
  bool loading = false;
  String? error;

  /// Waiting for the user to say yes in the browser.
  bool connecting = false;

  /// The one pull request or issue that is open, over the list.
  GitHubDetailModel? detail;

  /// A new issue is being written, and whether it is on its way.
  bool drafting = false, submitting = false;

  /// Goes up when the list starts from the top again.
  int top = 0;

  /// The list shows its first rows. Only then does it read itself again on
  /// its own, so it never jumps while the user reads further down.
  bool listAtTop = true;
  int _asked = 0;
  int? _seen;
  bool _gone = false;

  bool get pulls => kind == gh.GhKind.pulls;

  /// The name to ask GitHub with.
  gh.GhRepo get apiRepo => github.real(repo) ?? repo;

  String get webUrl => '${gh.githubRepoUrl(repo: apiRepo)}/${pulls ? 'pulls' : 'issues'}';

  Future<void> _start() async {
    if (await github.look()) load();
    if (!_gone) notifyListeners();
  }

  /// Shows the list of `kind` for `repo`, from the top.
  void show(gh.GhRepo repo, gh.GhKind kind) {
    if (repo == this.repo && kind == this.kind && detail == null && !drafting) return;
    this.repo = repo;
    this.kind = kind;
    _seen = null;
    open = true;
    _closeDetail();
    drafting = false;
    page = null;
    load();
  }

  /// Shows the list again when the number on the tab bar changes.
  void _followCounts() {
    if (_gone) return;
    if (github.ready == false && detail != null) _closeDetail();
    final summary = github.summary(repo);
    if (summary == null) return notifyListeners();
    final count = pulls ? summary.pulls : summary.issues;
    final changed = _seen != null && _seen != count;
    _seen = count;
    if (changed && open && detail == null && !drafting && filter.trim().isEmpty && !loading && listAtTop) load();
    notifyListeners();
  }

  Future<void> load({bool more = false}) async {
    if (github.ready != true || _gone) return;
    final after = more ? page?.next : null;
    if (more && after == null) return;
    final asked = ++_asked;
    loading = true;
    error = null;
    notifyListeners();
    try {
      // Search finds nothing under a moved repository's old name.
      if (github.real(repo) == null) {
        final summary = await gh.githubSummary(repo: repo);
        if (_gone || asked != _asked) return;
        _seen = pulls ? summary.pulls : summary.issues;
        github.learned(repo, summary);
      }
      final found = await gh.githubList(repo: apiRepo, kind: kind, open: open, query: filter, after: after);
      if (_gone || asked != _asked) return;
      final shown = page;
      if (more && shown != null) {
        page = gh.GhPage(items: [...shown.items, ...found.items], open: found.open, closed: found.closed, next: found.next);
      } else {
        page = found;
        top++;
      }
    } on Object catch (e) {
      if (_gone || asked != _asked) return;
      failed(e);
    }
    loading = false;
    notifyListeners();
  }

  /// Shows what went wrong. When GitHub's access is gone, Connect shows again.
  void failed(Object e) {
    if (_off(e)) {
      _closeDetail();
      github.dropped();
    }
    error = _say(e);
    notifyListeners();
  }

  /// Asks GitHub, in the browser, to let Somme see the user's repositories.
  Future<void> connect() async {
    if (connecting) return;
    connecting = true;
    error = null;
    notifyListeners();
    try {
      await gh.githubConnect();
      if (_gone) return;
      connecting = false;
      github.connected();
      load();
    } on Object catch (e) {
      if (_gone) return;
      // Cancel is not an error to show.
      if (connecting) error = _say(e);
      connecting = false;
      notifyListeners();
    }
  }

  void cancelConnect() {
    if (!connecting) return;
    connecting = false;
    data.cancelSignIn();
    notifyListeners();
  }

  /// Asks GitHub again for what the panel shows, and for the tab bar's numbers.
  void refresh() {
    github.refresh(repo, now: true);
    final shown = detail;
    shown != null ? shown.load() : load();
  }

  /// Opens Somme's page on github.com, where the user can let it see more
  /// organizations. An organization may also need an owner to approve it.
  Future<void> manageAccess() async {
    try {
      final page = Uri.parse(await gh.githubAccessPage());
      if (page.scheme == 'https') await launchUrl(page);
    } on Object catch (e) {
      error = _say(e);
      notifyListeners();
    }
  }

  void setOpen(bool open) {
    if (this.open == open) return;
    this.open = open;
    load();
  }

  void setFilter(String text) {
    filter = text;
    load();
  }

  void openItem(int number) {
    if (github.ready != true) return;
    _closeDetail();
    drafting = false;
    error = null;
    detail = GitHubDetailModel(apiRepo, kind, number, onChanged: _itemChanged, onFailed: failed)..addListener(notifyListeners);
    notifyListeners();
  }

  /// Something changed on GitHub: the list and the tab bar's numbers are old.
  void _itemChanged() {
    load();
    github.refresh(repo, now: true);
  }

  void _closeDetail() {
    final gone = detail;
    if (gone == null) return;
    detail = null;
    gone.removeListener(notifyListeners);
    // Its widgets are still on screen for this frame.
    scheduleMicrotask(gone.dispose);
  }

  /// Back from a pull request or issue, or a new issue, to the list.
  void back() {
    _closeDetail();
    drafting = false;
    error = null;
    notifyListeners();
  }

  void newIssue() {
    _closeDetail();
    drafting = true;
    error = null;
    notifyListeners();
  }

  Future<void> submitIssue(String title, String body) async {
    title = title.trim();
    if (title.isEmpty || submitting) return;
    submitting = true;
    error = null;
    notifyListeners();
    try {
      final number = await gh.githubCreateIssue(repo: apiRepo, title: title, body: body);
      if (_gone) return;
      submitting = false;
      drafting = false;
      kind = gh.GhKind.issues;
      _itemChanged();
      openItem(number);
    } on Object catch (e) {
      if (_gone) return;
      submitting = false;
      failed(e);
    }
  }

  @override
  void dispose() {
    _gone = true;
    github.removeListener(_followCounts);
    if (connecting) data.cancelSignIn();
    final shown = detail;
    detail = null;
    shown?.removeListener(notifyListeners);
    shown?.dispose();
    super.dispose();
  }
}

enum GhSection { conversation, commits, checks, files }

/// One pull request or issue: what its page on GitHub shows, and what the
/// user may do there.
class GitHubDetailModel extends ChangeNotifier {
  GitHubDetailModel(this.repo, this.kind, this.number, {required this.onChanged, required this.onFailed}) {
    load();
  }

  /// How often to ask again while GitHub works out whether it can merge.
  static const _mergeableRetries = 4;

  final gh.GhRepo repo;
  final gh.GhKind kind;
  final int number;

  /// Something changed on GitHub, so the list is out of date.
  final VoidCallback onChanged;

  /// GitHub's access is gone.
  final void Function(Object error) onFailed;

  gh.GhOpened? opened;
  String? error;
  GhSection section = GhSection.conversation;

  /// Read when their part first shows.
  List<gh.GhCommit>? commits;
  String? commitsError;
  List<git.FileDiff>? diff;
  String? diffError;
  final folds = DiffFolds();

  /// The changed files show old and new side by side, not one under the other.
  bool split = false;

  void toggleSplit() {
    split = !split;
    notifyListeners();
  }

  /// The repository's labels, for the label picker.
  List<gh.GhLabel> repoLabels = const [];

  /// A change is on its way to GitHub.
  bool busy = false;
  gh.GhMerge mergeMethod = gh.GhMerge.merge;
  bool confirmingMerge = false;
  bool editingTitle = false;

  /// Goes up when a change went through, so the comment box empties.
  int sent = 0;
  int _asked = 0, _retries = 0;
  bool _gone = false;
  Timer? _later;

  bool get pull => kind == gh.GhKind.pulls;
  gh.GhDetail? get detail => opened?.detail;

  String get webUrl => '${gh.githubRepoUrl(repo: repo)}/${pull ? 'pull' : 'issues'}/$number';
  String commitUrl(String sha) => '${gh.githubRepoUrl(repo: repo)}/commit/$sha';

  /// The ways this repository lets a pull request merge.
  List<gh.GhMerge> get methods {
    final info = opened?.info;
    if (info == null) return const [];
    return [if (info.mergeCommit) gh.GhMerge.merge, if (info.squash) gh.GhMerge.squash, if (info.rebase) gh.GhMerge.rebase];
  }

  /// People who took part, to offer first after an `@`.
  List<gh.GhUser> get takingPart {
    final found = opened;
    if (found == null) return const [];
    final seen = <String>{};
    return [
      found.detail.user,
      for (final event in found.events)
        ...switch (event) {
          gh.GhEvent_Comment(:final author) || gh.GhEvent_Review(:final author) => [author],
          gh.GhEvent_Note(:final actor) => [actor],
          gh.GhEvent_Commit() => const <gh.GhUser>[],
        },
    ].where((user) => user.login.isNotEmpty && seen.add(user.login)).toList();
  }

  /// Reads the page again: the item, the repository's rules and the conversation.
  Future<void> load() async {
    if (_gone) return;
    final asked = ++_asked;
    final first = opened == null;
    try {
      final found = await gh.githubOpen(repo: repo, kind: kind, number: number, withLabels: first);
      if (_gone || asked != _asked) return;
      if (first || !methods.contains(mergeMethod)) {
        final info = found.info;
        mergeMethod = info.mergeCommit
            ? gh.GhMerge.merge
            : info.squash
            ? gh.GhMerge.squash
            : info.rebase
            ? gh.GhMerge.rebase
            : gh.GhMerge.merge;
      }
      opened = found;
      error = null;
      if (found.repoLabels.isNotEmpty) repoLabels = found.repoLabels;
      // GitHub works out whether a pull request merges cleanly in the background.
      final unknown = found.detail.head != null && found.detail.state == 'open' && found.detail.mergeable == null;
      if (unknown && _retries < _mergeableRetries) {
        _retries++;
        _later?.cancel();
        _later = Timer(const Duration(seconds: 3), load);
      }
    } on Object catch (e) {
      if (_gone || asked != _asked) return;
      _fail(e);
    }
    notifyListeners();
  }

  void _fail(Object e) {
    if (_off(e)) return onFailed(e);
    error = _say(e);
    notifyListeners();
  }

  /// Sends a change to GitHub, then reads the page again.
  Future<bool> _act(Future<void> Function() call) async {
    if (busy || _gone) return false;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await call();
      if (_gone) return false;
      busy = false;
      confirmingMerge = false;
      editingTitle = false;
      sent++;
      load();
      onChanged();
      notifyListeners();
      return true;
    } on Object catch (e) {
      if (_gone) return false;
      busy = false;
      _fail(e);
      return false;
    }
  }

  void say(String problem) {
    error = problem;
    notifyListeners();
  }

  Future<bool> comment(String text) async {
    final body = text.trim();
    if (body.isEmpty) return false;
    return _act(() => gh.githubComment(repo: repo, number: number, body: body));
  }

  /// Closes or reopens, with the comment typed so far.
  Future<bool> setOpen(bool open, {bool notPlanned = false, String comment = ''}) =>
      _act(() => gh.githubSetOpen(repo: repo, number: number, open: open, notPlanned: notPlanned, comment: comment));

  Future<bool> review(gh.GhReview event, String text) async {
    final body = text.trim();
    if (event != gh.GhReview.approve && body.isEmpty) {
      say('Write what should change in the comment box first.');
      return false;
    }
    return _act(() => gh.githubReview(repo: repo, number: number, event: event, body: body));
  }

  void askMerge(bool ask) {
    confirmingMerge = ask;
    notifyListeners();
  }

  void setMergeMethod(gh.GhMerge method) {
    mergeMethod = method;
    notifyListeners();
  }

  Future<bool> merge() async {
    final sha = detail?.head?.sha;
    if (sha == null) return false;
    return _act(() => gh.githubMerge(repo: repo, number: number, method: mergeMethod, sha: sha));
  }

  Future<bool> readyForReview() async {
    final id = detail?.nodeId;
    if (id == null) return false;
    return _act(() => gh.githubReadyForReview(nodeId: id));
  }

  Future<bool> deleteBranch() async {
    final branch = detail?.head?.name;
    if (branch == null) return false;
    return _act(() => gh.githubDeleteBranch(repo: repo, branch: branch));
  }

  Future<bool> toggleLabel(String name) async {
    final found = detail;
    if (found == null) return false;
    final names = [for (final label in found.labels) label.name];
    names.contains(name) ? names.remove(name) : names.add(name);
    return _act(() => gh.githubSetLabels(repo: repo, number: number, names: names));
  }

  void editTitle(bool editing) {
    editingTitle = editing;
    notifyListeners();
  }

  Future<bool> rename(String title) async {
    title = title.trim();
    if (title.isEmpty) return false;
    return _act(() => gh.githubRename(repo: repo, number: number, title: title));
  }

  void showSection(GhSection next) {
    section = next;
    if (next == GhSection.commits && commits == null) _loadCommits();
    if (next == GhSection.files && diff == null) _loadDiff();
    notifyListeners();
  }

  Future<void> _loadCommits() async {
    commitsError = null;
    try {
      final found = await gh.githubCommits(repo: repo, number: number);
      if (_gone) return;
      commits = found;
    } on Object catch (e) {
      if (_gone) return;
      commitsError = _say(e);
    }
    notifyListeners();
  }

  Future<void> _loadDiff() async {
    diffError = null;
    try {
      final found = await gh.githubDiff(repo: repo, number: number);
      if (_gone) return;
      diff = found;
    } on Object catch (e) {
      if (_gone) return;
      diffError = _say(e);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    _later?.cancel();
    folds.dispose();
    super.dispose();
  }
}

/// Offers people to mention while an `@name` is typed in a text box.
class Mentions extends ChangeNotifier {
  Mentions(this.repo);

  static const _shownMost = 8;

  /// GitHub is asked once typing pauses this long.
  static const _pause = Duration(milliseconds: 150);

  final gh.GhRepo repo;

  /// People who took part, suggested before anyone else.
  List<gh.GhPerson> takingPart = const [];

  /// What GitHub suggested for each thing typed.
  final Map<String, List<gh.GhPerson>> _found = {};

  /// The mention being typed: where its `@` is, and what follows it.
  (int, String)? typing;
  List<gh.GhPerson> shown = const [];
  int selected = 0;
  Timer? _wait;
  bool _gone = false;

  bool get isOpen => typing != null && shown.isNotEmpty;

  void setTakingPart(Iterable<gh.GhUser> users) {
    takingPart = [for (final user in users) gh.GhPerson(login: user.login, name: null, avatarUrl: user.avatarUrl)];
  }

  /// The `@mention` being typed just before `cursor`: where its `@` is, and
  /// what follows it so far.
  static (int, String)? typingAt(String text, int cursor) {
    if (cursor < 0 || cursor > text.length) return null;
    final before = text.substring(0, cursor);
    final at = before.lastIndexOf('@');
    if (at < 0) return null;
    final typed = before.substring(at + 1);
    if (typed.length > 39 || !RegExp(r'^[A-Za-z0-9-]*$').hasMatch(typed)) return null;
    // Not the middle of a word, like an email address.
    if (at > 0 && RegExp(r'[\p{L}\p{N}_`]', unicode: true).hasMatch(before[at - 1])) return null;
    return (at, typed);
  }

  static bool _matches(gh.GhPerson person, String typed) {
    final want = typed.toLowerCase();
    return person.login.toLowerCase().startsWith(want) || (person.name?.toLowerCase().split(RegExp(r'\s+')).any((word) => word.startsWith(want)) ?? false);
  }

  /// Follows the text box: call when its text or caret changes.
  void follow(String text, int cursor) {
    final next = typingAt(text, cursor);
    if (next == typing) return;
    final changed = next?.$2 != typing?.$2;
    typing = next;
    if (changed) {
      selected = 0;
      _ask();
    }
    _show();
  }

  /// Asks GitHub who matches, unless it already said.
  void _ask() {
    _wait?.cancel();
    final typed = typing?.$2;
    if (typed == null || _found.containsKey(typed)) return;
    _wait = Timer(_pause, () async {
      try {
        final people = await gh.githubMentionable(repo: repo, query: typed);
        if (_gone) return;
        _found[typed] = people;
        _show();
      } on Object {
        // No one to offer is fine.
      }
    });
  }

  void _show() {
    final next = <gh.GhPerson>[];
    final typed = typing?.$2;
    if (typed != null) {
      // While GitHub is asked, what it said for less of the name still fits.
      var found = const <gh.GhPerson>[];
      for (var end = typed.length; end >= 0; end--) {
        final had = _found[typed.substring(0, end)];
        if (had != null) {
          found = had;
          break;
        }
      }
      for (final person in [...takingPart, ...found]) {
        if (next.length >= _shownMost || !_matches(person, typed) || next.any((had) => had.login == person.login)) continue;
        // GitHub's answer has their full name.
        next.add(found.where((it) => it.login == person.login).firstOrNull ?? person);
      }
    }
    shown = next;
    selected = next.isEmpty ? 0 : selected.clamp(0, next.length - 1);
    notifyListeners();
  }

  void close() {
    if (typing == null) return;
    typing = null;
    shown = const [];
    notifyListeners();
  }

  void step(int by) {
    if (shown.isEmpty) return;
    selected = (selected + by) % shown.length;
    notifyListeners();
  }

  /// The text with the picked person in place of what was typed, and where
  /// the caret goes. Null when nothing is being typed.
  (String, int)? pick(int index, String text, int cursor) {
    final at = typing?.$1;
    final person = shown.elementAtOrNull(index);
    if (at == null || person == null || cursor > text.length || at > cursor) return null;
    typing = null;
    shown = const [];
    notifyListeners();
    final put = '@${person.login} ';
    return (text.replaceRange(at, cursor, put), at + put.length);
  }

  @override
  void dispose() {
    _gone = true;
    _wait?.cancel();
    super.dispose();
  }
}
