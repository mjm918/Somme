import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../src/rust/api/ai.dart' as ai;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/motion.dart';
import '../../widgets/pick_menu.dart';
import '../github/github_widgets.dart' show Busy;
import 'parts.dart';
import 'settings_page.dart';

/// What the AI page shows that is not a plain setting: the providers, which
/// keys are saved, and what each use has picked.
class AiModel extends ChangeNotifier {
  ai.AiStateDto? state;

  Future<void> refresh() async {
    try {
      state = await ai.aiState();
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
    notifyListeners();
  }

  ai.AiProviderDto? provider(String id) {
    for (final p in state?.providers ?? const <ai.AiProviderDto>[]) {
      if (p.id == id) return p;
    }
    return null;
  }
}

final aiModel = AiModel();

Map<String, dynamic> _ai() => (core.settings['ai'] as Map?)?.cast<String, dynamic>() ?? const {};
bool _flag(String name) => _ai()[name] == true;
String _text(String name) => _ai()[name] is String ? _ai()[name] as String : '';
void _set(String name, Object? value) => core.settings.set({
  'ai': {name: value},
});

const _keySaved = 'A key is saved, locked with your master password. Paste a new one to replace it.';

/// Settings → AI.
class AiSettings extends StatefulWidget {
  const AiSettings({super.key});

  @override
  State<AiSettings> createState() => _AiSettingsState();
}

class _AiSettingsState extends State<AiSettings> {
  @override
  void initState() {
    super.initState();
    aiModel.refresh();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([core.settings, aiModel]),
      builder: (context, _) {
        final off = !_flag('on');
        Widget toggle(String title, String name, String note, {bool waits = true}) => Dim(
          off: waits && off,
          child: SettingRow(
            title: title,
            note: note,
            control: WSwitch(value: _flag(name), label: title, onChanged: (v) => _set(name, v)),
          ),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingGroup(
              'AI',
              first: true,
              note: 'Somme works fully without AI. When it is on, it uses your own LLM and Jev keys below. Nothing goes to an AI service while it is off.',
              children: [
                toggle('Use AI', 'on', 'Turns every AI feature on or off at once.', waits: false),
                toggle(
                  'Guard checks',
                  'guard',
                  "Jev or the LLM checks agents' commands against your guard rules. When off, only the quick check on this ${os.deviceWord} runs.",
                ),
              ],
            ).rise(),
            Dim(
              off: off,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _Memory(key: Key('ai-memory')).rise(1),
                  const _Providers(key: Key('ai-llm')).rise(2),
                  SettingGroup(
                    'Jev',
                    note: 'Jev answers yes or no questions with how sure it is. The guard asks Jev first, then the LLM.',
                    children: const [_JevForm(key: Key('ai-jev'))],
                  ).rise(3),
                  SettingGroup(
                    'Web',
                    note: 'Agents read web pages to look up how to do things. To let them search the web too, pick a search service and add its key.',
                    children: const [_SearchForm(key: Key('ai-search'))],
                  ).rise(4),
                  SettingGroup(
                    'Tool servers (MCP)',
                    note:
                        "More tools for agents, like GitHub, Slack, Notion or a database, from MCP servers. Paste the setup text a server's page shows for Claude or Cursor. Put keys in Automations → Vault values and write {{vault.NAME}} for them. Agents ask you before a tool changes anything, and automations use only the tools you let them.",
                    children: const [_ToolServers(key: Key('ai-tools'))],
                  ).rise(5),
                  SettingGroup(
                    'Terminal',
                    note: 'Ask for a command in plain words, right where you type commands.',
                    children: [
                      toggle(
                        'Ask in the command box',
                        'ask',
                        'Start a line with > and type a question, like >how much disk is free. The LLM answers with a command. It gets your question, the system, the shell and the folder path, never what the terminal shows. Nothing runs until you say so.',
                        waits: false,
                      ),
                      const _UseRow('Model for asking', 'ask', note: 'A small, quick model is enough here.'),
                    ],
                  ).rise(5),
                  SettingGroup(
                    'Automations',
                    note: 'AI steps and building by chatting. Each uses the main model unless you pick another here.',
                    children: [
                      toggle(
                        'Build by chatting',
                        'builder',
                        'Describe an automation and the LLM puts its steps on the canvas. Nothing runs until you press Run.',
                        waits: false,
                      ),
                      toggle(
                        'Let the builder look around',
                        'builderLooks',
                        'While building, it may run commands that only look, like listing folders and their sizes, on this ${os.deviceWord} and your servers, so its steps fit the real machine. What they show goes to the LLM with secrets taken out.',
                        waits: false,
                      ),
                      const _UseRow('Model for building', 'builder', note: "The chat's model. You can pick it in the chat too."),
                      toggle('Decide steps', 'decide', "Yes or no questions about a step's output. Jev answers first, then the LLM.", waits: false),
                      const _UseRow('Model for Decide', 'decide'),
                      toggle('Write steps', 'write', 'The LLM writes text, like a short summary for a notification.', waits: false),
                      const _UseRow('Model for Write', 'write'),
                      toggle(
                        'Agent steps',
                        'agent',
                        'An LLM with a goal runs commands, reads and changes files on the places you pick. The guard checks each thing it does. Use a model that calls tools.',
                        waits: false,
                      ),
                      const _UseRow('Model for Agent', 'agent'),
                      toggle(
                        'Agents may use the screen',
                        'computer',
                        "Agent steps you allow see this ${os.deviceWord}'s screen, click and type, in the apps you name only. Screenshots go to your LLM and are not kept. A bar at the top shows when it happens; press Esc to stop. Use a model that reads images; small local models often miss what they click.",
                        waits: false,
                      ),
                      const _ScreenAccess(),
                      const _CallsRow(),
                    ],
                  ).rise(6),
                  SettingGroup(
                    'Skills',
                    note:
                        'Know-how agents read for kinds of jobs. Add more from a link: the same skills Hermes Agent and Claude use. The assistant saves what worked as new ones, with your OK.',
                    children: const [_Skills(key: Key('ai-skills'))],
                  ).rise(7),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------- memory

/// What the assistant learned about this user, set apart so it is easy to
/// see, and to forget what is wrong or private.
class _Memory extends StatefulWidget {
  const _Memory({super.key});

  @override
  State<_Memory> createState() => _MemoryState();
}

class _MemoryState extends State<_Memory> {
  List<String> _facts = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    try {
      _facts = ai.aiMemory();
    } on Object {
      _facts = const [];
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final (headline, said) = switch (_facts.length) {
      0 => ('Nothing remembered yet', 'The assistant keeps short facts it learns about you and your machines, like where your projects are.'),
      1 => ('1 thing remembered', 'Each chat starts with it. Forget it if it is wrong or private.'),
      final count => ('$count things remembered', 'Each chat starts with these. Forget anything wrong or private.'),
    };
    return SettingGroup(
      'Memory',
      children: [
        SettingRow(title: headline, note: said, control: const SizedBox.shrink()),
        for (final fact in _facts)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
            child: Row(
              children: [
                Expanded(child: Text(fact, style: t.body.copyWith(height: 1.45))),
                const SizedBox(width: 8),
                WIconButton(
                  icon: LucideIcons300.x,
                  label: 'Forget this',
                  size: 26,
                  iconSize: 14,
                  onTap: () {
                    ai.aiForget(text: fact);
                    setState(_load);
                  },
                ),
              ],
            ),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------- providers

/// The LLM providers: a row for each, and the fields of the one being set up.
class _Providers extends StatefulWidget {
  const _Providers({super.key});

  @override
  State<_Providers> createState() => _ProvidersState();
}

class _ProvidersState extends State<_Providers> {
  /// The provider whose fields show.
  String? _editing;

  /// The provider waiting for a second click to be removed.
  String? _removing;

  /// With one provider, its fields show at once.
  bool _opened = false;

  void _add() {
    try {
      final id = ai.aiAddProvider();
      core.settings.load();
      setState(() {
        _editing = id;
        _removing = null;
        _opened = true;
      });
      aiModel.refresh();
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  Future<void> _remove(String id) async {
    setState(() {
      if (_editing == id) _editing = null;
      _removing = null;
    });
    try {
      await ai.aiRemoveProvider(id: id);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
    core.settings.load();
    await aiModel.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final providers = aiModel.state?.providers ?? const <ai.AiProviderDto>[];
    if (!_opened && aiModel.state != null) {
      _opened = true;
      if (providers.length == 1) _editing = providers.first.id;
    }
    return SettingGroup(
      'LLM',
      note:
          'Add each LLM service you use, each with its own key: a provider, or any server that speaks the OpenAI API. The main one is used unless a use below, or the chat, picks another. A server on this ${os.deviceWord}, like Ollama, keeps everything here.',
      children: [
        for (final p in providers)
          Column(
            key: ValueKey(p.id),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
                child: Row(
                  children: [
                    AppIcon(p.ready ? LucideIcons300.circleCheck : LucideIcons300.circleDashed, size: 16, color: p.ready ? t.ok : t.t3),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text.rich(
                            TextSpan(
                              text: p.label,
                              children: [
                                if (p.main)
                                  TextSpan(
                                    text: '  Main',
                                    style: t.caption.copyWith(color: t.accentText),
                                  ),
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.body.copyWith(height: 1.25, fontWeight: FontWeight.w500),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            p.model.trim().isEmpty ? 'No model picked yet' : (p.ready ? p.model.trim() : '${p.model.trim()} · needs a key'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.caption,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    if (_removing == p.id) ...[
                      Text('Remove it and its key?', style: t.caption.copyWith(color: t.tx)),
                      const SizedBox(width: 10),
                      SetButton('Remove', danger: true, onTap: () => _remove(p.id)),
                      const SizedBox(width: 8),
                      SetButton('Cancel', quiet: true, onTap: () => setState(() => _removing = null)),
                    ] else ...[
                      if (!p.main) ...[
                        SetButton(
                          'Make main',
                          quiet: true,
                          onTap: () {
                            _set('mainProvider', p.id);
                            aiModel.refresh();
                          },
                        ),
                        const SizedBox(width: 8),
                      ],
                      SetButton(
                        _editing == p.id ? 'Close' : 'Edit',
                        onTap: () => setState(() {
                          _editing = _editing == p.id ? null : p.id;
                          _removing = null;
                        }),
                      ),
                      const SizedBox(width: 4),
                      WIconButton(icon: LucideIcons300.trash2, label: 'Remove', size: 28, iconSize: 14, onTap: () => setState(() => _removing = p.id)),
                    ],
                  ],
                ),
              ),
              AnimatedSize(
                duration: Motion.rise,
                curve: Motion.smooth,
                alignment: Alignment.topCenter,
                child: _editing == p.id ? _ProviderForm(key: ValueKey('form-${p.id}'), id: p.id) : const SizedBox(width: double.infinity),
              ),
            ],
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Row(
            children: [
              SetButton('Add provider', icon: LucideIcons300.plus, primary: providers.isEmpty, onTap: _add),
              if (providers.isEmpty) ...[const SizedBox(width: 12), Expanded(child: Text('No LLM yet. Add one to use AI.', style: t.caption))],
            ],
          ),
        ),
      ],
    );
  }
}

enum _Then { save, test, models, removeKey }

/// The fields for one LLM: pick a provider, paste the key, then pick one of
/// the models it lists.
class _ProviderForm extends StatefulWidget {
  const _ProviderForm({super.key, required this.id});
  final String id;

  @override
  State<_ProviderForm> createState() => _ProviderFormState();
}

class _ProviderFormState extends State<_ProviderForm> {
  static const _other = '\u0000other';

  late final List<ai.AiPresetDto> _presets = ai.aiPresets();
  final _name = TextEditingController();
  final _address = TextEditingController();
  final _key = TextEditingController();
  final _model = TextEditingController();

  /// The models the server listed, to pick from.
  List<String>? _listed;

  /// The user types the model instead of picking it.
  bool _typing = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final p = aiModel.provider(widget.id);
    if (p == null) return;
    _name.text = p.name;
    _address.text = p.baseUrl;
    _model.text = p.model;
    if (p.models.length > 1) _listed = p.models;
  }

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    _key.dispose();
    _model.dispose();
    super.dispose();
  }

  /// Saves the name, address and model to the settings.
  void _saveFields() {
    ai.aiSetProvider(id: widget.id, name: _name.text, baseUrl: _address.text, model: _model.text);
    core.settings.load();
  }

  /// Fills in the provider's address. A server on this computer needs no
  /// key, so its models are listed at once.
  void _pickProvider(String name) {
    ai.AiPresetDto? preset;
    for (final known in _presets) {
      if (known.name == name) preset = known;
    }
    setState(() {
      _address.text = preset?.baseUrl ?? '';
      _listed = null;
      _typing = false;
      tell(switch (preset) {
        null => (true, "Type the server's address, up to the version, like https://example.com/v1."),
        final preset when preset.needsKey => (true, 'Paste your ${preset.name} key, then press Save to see its models.'),
        _ => null,
      });
    });
    if (preset != null && !preset.needsKey) _run(_Then.models);
  }

  /// Uses a model picked from the list.
  void _pickModel(String name) {
    _model.text = name;
    _saveFields();
    tell((true, 'Using $name.'));
    aiModel.refresh();
  }

  /// Saves everything, then does [then] with the service: test it, or list
  /// its models. Saving the key lists its models too.
  Future<void> _run(_Then then) async {
    if (_busy) return;
    _saveFields();
    final typed = _key.text.trim();
    final savingKey = typed.isNotEmpty || then == _Then.removeKey;
    final doing = then == _Then.save && _address.text.trim().isNotEmpty ? _Then.models : then;
    setState(() {
      _busy = true;
    });
    Said said;
    try {
      if (savingKey) {
        await ai.aiSaveKey(name: widget.id, key: then == _Then.removeKey ? '' : typed);
        _key.clear();
      }
      switch (doing) {
        case _Then.save:
          said = (true, 'Saved.');
        case _Then.removeKey:
          said = (true, 'The key is removed.');
        case _Then.test:
          said = (true, await ai.aiTest(name: widget.id));
        case _Then.models:
          if (_address.text.trim().isEmpty) {
            said = (false, 'Pick a provider or type the address first.');
          } else {
            said = await _listModels();
          }
      }
    } on Object catch (e) {
      said = (false, sayError(e));
    }
    core.settings.load();
    await aiModel.refresh();
    if (!mounted) return;
    setState(() => _busy = false);
    tell(said);
  }

  /// Puts the listed models in the model list. A failed list still leaves
  /// the model to type.
  Future<Said> _listModels() async {
    List<String> models;
    try {
      models = await ai.aiModels(id: widget.id);
    } on Object catch (e) {
      return _noModels('Could not list models: ${sayError(e)}.');
    }
    if (models.isEmpty) return _noModels('The server listed no models.');
    final current = _model.text.trim();
    final known = models.contains(current);
    _listed = models;
    _typing = current.isNotEmpty && !known;
    final found = models.length == 1 ? 'Found 1 model.' : 'Found ${models.length} models.';
    return (true, known ? '$found Using $current.' : '$found Pick one.');
  }

  Said _noModels(String why) {
    _listed = null;
    _typing = true;
    return (false, '$why Type the model’s name instead.');
  }

  @override
  Widget build(BuildContext context) {
    final p = aiModel.provider(widget.id);
    final address = ai.aiAddress(baseUrl: _address.text);
    final hasKey = p?.hasKey ?? false;
    final groups = <PickGroup<String>>[];
    for (final preset in _presets) {
      if (groups.isEmpty || groups.last.title != preset.group) groups.add(PickGroup(preset.group, []));
      groups.last.items.add(Pick(preset.name, preset.name));
    }
    groups.add(const PickGroup('Other', [Pick(_other, 'Another OpenAI-compatible server')]));
    final listed = _listed;
    final picking = listed != null && !_typing;
    return Padding(
      padding: const EdgeInsets.fromLTRB(39, 2, 12, 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          twoFields(
            FieldLabel('Name', child: setField(_name, hint: p?.label)),
            FieldLabel(
              'Provider',
              child: WPick<String>(
                value: _address.text.trim().isEmpty ? null : (address.preset ?? _other),
                groups: groups,
                height: 30,
                hint: 'Pick a provider',
                find: 'Find a provider',
                onChanged: _pickProvider,
              ),
            ),
          ),
          const SizedBox(height: 11),
          FieldLabel(
            'Address',
            note: address.said.isEmpty ? null : address.said,
            child: setField(_address, hint: 'https://api.openai.com/v1', onChanged: (_) => setState(() {})),
          ),
          const SizedBox(height: 11),
          twoFields(
            FieldLabel(
              'API key',
              note: hasKey ? _keySaved : (address.local ? 'A server on this ${os.deviceWord} needs no key.' : 'No key is saved yet.'),
              child: setField(_key, hint: 'Paste your API key', obscure: true),
            ),
            FieldLabel(
              'Model',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (picking)
                    WPick<String>(
                      value: listed.contains(_model.text.trim()) ? _model.text.trim() : null,
                      groups: [
                        PickGroup('', [for (final model in listed) Pick(model, model)]),
                      ],
                      height: 30,
                      hint: 'Pick a model',
                      find: 'Find a model',
                      enabled: !_busy,
                      onChanged: _pickModel,
                    )
                  else
                    setField(_model, hint: "Type the model's name, like gpt-4o-mini"),
                  if (picking)
                    TextLink('Type a name instead', () => setState(() => _typing = true))
                  else if (listed != null)
                    TextLink('Pick from the list', () => setState(() => _typing = false)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 13),
          FormFoot(
            busy: _busy,
            buttons: [
              SetButton('Save', primary: true, onTap: _busy ? null : () => _run(_Then.save)),
              SetButton('Find models', onTap: _busy ? null : () => _run(_Then.models)),
              SetButton('Test', onTap: _busy ? null : () => _run(_Then.test)),
              if (hasKey) SetButton('Remove key', icon: LucideIcons300.trash2, quiet: true, onTap: _busy ? null : () => _run(_Then.removeKey)),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- jev

class _JevForm extends StatefulWidget {
  const _JevForm({super.key});

  @override
  State<_JevForm> createState() => _JevFormState();
}

class _JevFormState extends State<_JevForm> {
  final _key = TextEditingController();
  late final _model = TextEditingController(text: _text('jevModel'));
  bool _busy = false;

  @override
  void dispose() {
    _key.dispose();
    _model.dispose();
    super.dispose();
  }

  Future<void> _run({bool test = false, bool remove = false}) async {
    if (_busy) return;
    final model = _model.text.trim();
    _set('jevModel', model.isEmpty ? (aiModel.state?.jevDefault ?? '') : model);
    final typed = _key.text.trim();
    final saving = remove || typed.isNotEmpty;
    setState(() {
      _busy = true;
    });
    Said said;
    try {
      if (saving) {
        await ai.aiSaveKey(name: 'jev', key: remove ? '' : typed);
        _key.clear();
      }
      said = (true, test ? await ai.aiTest(name: 'jev') : (remove ? 'The key is removed.' : 'Saved.'));
    } on Object catch (e) {
      said = (false, sayError(e));
    }
    await aiModel.refresh();
    if (!mounted) return;
    setState(() => _busy = false);
    tell(said);
  }

  @override
  Widget build(BuildContext context) {
    final hasKey = aiModel.state?.jevKey ?? false;
    return Padding(
      padding: formPad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          twoFields(
            FieldLabel(
              'API key',
              note: hasKey ? _keySaved : 'No key is saved yet.',
              child: setField(_key, hint: 'Paste your API key', obscure: true),
            ),
            FieldLabel('Model', child: setField(_model, hint: aiModel.state?.jevDefault ?? 'Model')),
          ),
          const SizedBox(height: 13),
          FormFoot(
            busy: _busy,
            buttons: [
              SetButton('Save', primary: true, onTap: _busy ? null : _run),
              SetButton('Test', onTap: _busy ? null : () => _run(test: true)),
              if (hasKey) SetButton('Remove key', icon: LucideIcons300.trash2, quiet: true, onTap: _busy ? null : () => _run(remove: true)),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- web search

/// The web search service and its key.
class _SearchForm extends StatefulWidget {
  const _SearchForm({super.key});

  @override
  State<_SearchForm> createState() => _SearchFormState();
}

class _SearchFormState extends State<_SearchForm> {
  late final List<ai.AiSearchDto> _services = ai.aiSearchServices();
  final _key = TextEditingController();
  late final _address = TextEditingController(text: _text('searchAddress'));
  bool _busy = false;

  @override
  void dispose() {
    _key.dispose();
    _address.dispose();
    super.dispose();
  }

  /// Saves the key and address, then tries a search when [test], or takes
  /// the key away when [remove].
  Future<void> _run({bool test = false, bool remove = false}) async {
    if (_busy) return;
    var address = _address.text.trim();
    while (address.endsWith('/')) {
      address = address.substring(0, address.length - 1);
    }
    _set('searchAddress', address);
    final typed = _key.text.trim();
    final saving = remove || typed.isNotEmpty;
    setState(() {
      _busy = true;
    });
    Said said;
    try {
      if (saving) {
        await ai.aiSaveKey(name: 'search', key: remove ? '' : typed);
        _key.clear();
      }
      said = (true, test ? await ai.aiTest(name: 'search') : (remove ? 'The key is removed.' : 'Saved.'));
    } on Object catch (e) {
      said = (false, sayError(e));
    }
    await aiModel.refresh();
    if (!mounted) return;
    setState(() => _busy = false);
    tell(said);
  }

  @override
  Widget build(BuildContext context) {
    final hasKey = aiModel.state?.searchKey ?? false;
    ai.AiSearchDto? picked;
    for (final service in _services) {
      if (service.id == _text('search')) picked = service;
    }
    return Padding(
      padding: formPad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          FieldLabel(
            'Search service',
            note: picked?.help,
            child: Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: 260,
                child: WSelect<String>(
                  value: picked?.id ?? '',
                  choices: [const Choice('', 'Off'), for (final service in _services) Choice(service.id, service.name)],
                  onChanged: (id) {
                    _set('search', id);
                    setState(() {});
                  },
                ),
              ),
            ),
          ),
          if (picked != null) ...[
            if (picked.needsAddress) ...[const SizedBox(height: 11), FieldLabel('Address', child: setField(_address, hint: 'https://searx.example.com'))],
            if (picked.needsKey) ...[
              const SizedBox(height: 11),
              FieldLabel(
                'API key',
                note: hasKey ? _keySaved : 'No key is saved yet.',
                child: setField(_key, hint: 'Paste your API key', obscure: true),
              ),
            ],
            const SizedBox(height: 13),
            FormFoot(
              busy: _busy,
              buttons: [
                SetButton('Save', primary: true, onTap: _busy ? null : _run),
                SetButton('Test', onTap: _busy ? null : () => _run(test: true)),
                if (hasKey && picked.needsKey)
                  SetButton('Remove key', icon: LucideIcons300.trash2, quiet: true, onTap: _busy ? null : () => _run(remove: true)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- tool servers

/// The tool servers: each one's state and switch, and a box to paste a new
/// one's setup text.
class _ToolServers extends StatefulWidget {
  const _ToolServers({super.key});

  @override
  State<_ToolServers> createState() => _ToolServersState();
}

class _ToolServersState extends State<_ToolServers> {
  static const _example =
      '"github": {\n  "command": "npx",\n  "args": ["-y", "@modelcontextprotocol/server-github"],\n  "env": {"GITHUB_PERSONAL_ACCESS_TOKEN": "{{vault.GITHUB_TOKEN}}"}\n}';

  final _paste = TextEditingController();
  List<ai.AiToolServerDto> _servers = const [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _paste.dispose();
    super.dispose();
  }

  void _load() {
    try {
      _servers = ai.aiToolServers();
    } on Object {
      _servers = const [];
    }
  }

  void _add() {
    try {
      final names = ai.aiToolAdd(text: _paste.text);
      _paste.clear();
      setState(_load);
      _start('Added ${names.join(', ')}.');
    } on Object catch (e) {
      tell((false, sayError(e)));
    }
  }

  /// Starts every server that is on, to show its tools.
  Future<void> _start([String? said]) async {
    if (_busy) return;
    setState(() => _busy = true);
    if (said != null) tell((true, '$said Starting it…'));
    Said after;
    try {
      final done = await ai.aiToolStart();
      after = (done.ok, done.said);
    } on Object catch (e) {
      after = (false, sayError(e));
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _load();
    });
    tell(after);
  }

  void _do(void Function() work, [String? said]) {
    Said? after;
    try {
      work();
      if (said != null) after = (true, said);
    } on Object catch (e) {
      after = (false, sayError(e));
    }
    setState(_load);
    tell(after);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, server) in _servers.indexed) ...[
          if (i > 0) const Padding(padding: EdgeInsets.only(left: 12), child: ThinLine()),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 9, 6, 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: WSwitch(
                    value: server.on_,
                    label: server.name,
                    onChanged: (on) => _do(() => ai.aiToolSetOn(name: server.name, on_: on)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(server.name, style: t.body.copyWith(height: 1.25, fontWeight: FontWeight.w500)),
                      const SizedBox(height: 2),
                      Text(
                        server.line,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.code.copyWith(fontSize: 11 * t.uiScale, color: t.t2, height: 1.35),
                      ),
                      const SizedBox(height: 2),
                      Text(server.said, style: t.caption.copyWith(height: 1.4, color: server.bad ? t.bad : null)),
                    ],
                  ),
                ),
                WIconButton(
                  icon: LucideIcons300.x,
                  label: 'Remove this server',
                  size: 26,
                  iconSize: 14,
                  onTap: () => _do(() => ai.aiToolRemove(name: server.name), 'Removed ${server.name}.'),
                ),
              ],
            ),
          ),
        ],
        if (_servers.isNotEmpty) const ThinLine(),
        Padding(
          padding: formPad,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              FieldLabel(
                'Add a server: paste its setup text',
                child: WField(
                  controller: _paste,
                  hint: _example,
                  mono: true,
                  lines: 5,
                  radius: 8,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(height: 13),
              FormFoot(
                busy: _busy,
                buttons: [
                  SetButton('Add', primary: true, onTap: _busy || _paste.text.trim().isEmpty ? null : _add),
                  SetButton('Start now', onTap: _busy ? null : _start),
                  SetButton(
                    'Open file',
                    quiet: true,
                    onTap: () {
                      try {
                        launchUrl(Uri.file(ai.aiToolFile()));
                      } on Object catch (e) {
                        core.notes.show(sayError(e), bad: true);
                      }
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- uses

/// Picks the provider and model for one use, from every provider set up.
/// The chat has one, and so has each use in Settings → AI.
class ModelPick extends StatelessWidget {
  const ModelPick(this.name, {super.key, this.bare = false});

  /// `builder`, `decide`, `write` or `agent`.
  final String name;

  /// Small and without a box, for the chat.
  final bool bare;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: aiModel,
      builder: (context, _) {
        final state = aiModel.state;
        final providers = state?.providers ?? const <ai.AiProviderDto>[];
        if (providers.isEmpty) return Text(bare ? 'Add an LLM in Settings → AI.' : 'Add an LLM first.', style: t.caption);
        var picked = ('', '');
        for (final use in state?.uses ?? const <ai.AiUseDto>[]) {
          if (use.name == name) picked = (use.provider, use.model);
        }
        ai.AiProviderDto? main;
        for (final p in providers) {
          if (p.main) main = p;
        }
        final groups = <PickGroup<(String, String)>>[
          if (main != null) PickGroup('Default', [Pick(('', ''), main.model.trim().isEmpty ? 'Main model' : 'Main model (${main.model.trim()})')]),
          for (final p in providers)
            PickGroup(p.label, [
              // What is picked shows, even when the provider no longer lists it.
              if (picked.$1 == p.id && picked.$2.isNotEmpty && !p.models.contains(picked.$2))
                Pick((p.id, picked.$2), picked.$2, shown: '${picked.$2} · ${p.label}'),
              for (final model in p.models) Pick((p.id, model), model, shown: '$model · ${p.label}'),
            ]),
        ];
        return WPick<(String, String)>(
          value: picked,
          groups: groups,
          hint: 'Pick a model',
          find: 'Find a model or provider',
          bare: bare,
          onChanged: (pick) {
            try {
              ai.aiPick(name: name, provider: pick.$1, model: pick.$2);
              core.settings.load();
              aiModel.refresh();
            } on Object catch (e) {
              core.notes.show(sayError(e), bad: true);
            }
          },
        );
      },
    );
  }
}

/// A row to pick the provider and model for one use.
class _UseRow extends StatelessWidget {
  const _UseRow(this.title, this.name, {this.note});
  final String title, name;
  final String? note;

  @override
  Widget build(BuildContext context) {
    return Dim(
      off: !_flag(name),
      child: SettingRow(
        title: title,
        note: note,
        control: SizedBox(width: 260, child: ModelPick(name)),
      ),
    );
  }
}

/// Whether agents can use this computer's screen, and on a Mac a button to
/// ask the system for access.
class _ScreenAccess extends StatefulWidget {
  const _ScreenAccess();

  @override
  State<_ScreenAccess> createState() => _ScreenAccessState();
}

class _ScreenAccessState extends State<_ScreenAccess> with WidgetsBindingObserver {
  late ai.AiScreenDto _screen = ai.aiScreen();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Access is given in the system's own settings, so look again on the way back.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) setState(() => _screen = ai.aiScreen());
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Dim(
      off: !_flag('computer'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
        child: Row(
          children: [
            AppIcon(_screen.ready ? LucideIcons300.circleCheck : LucideIcons300.circleAlert, size: 15, color: _screen.ready ? t.ok : t.warn),
            const SizedBox(width: 9),
            Expanded(child: Text(_screen.said, style: t.caption.copyWith(height: 1.4))),
            if (_screen.canAsk) ...[
              const SizedBox(width: 12),
              SetButton(
                'Ask macOS',
                onTap: () {
                  ai.aiScreenAsk();
                  setState(() => _screen = ai.aiScreen());
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// How many AI calls one run may make.
class _CallsRow extends StatefulWidget {
  const _CallsRow();

  @override
  State<_CallsRow> createState() => _CallsRowState();
}

class _CallsRowState extends State<_CallsRow> {
  late final _calls = TextEditingController(text: '${(_ai()['runAiCalls'] as num?)?.toInt() ?? 200}');

  @override
  void dispose() {
    _calls.dispose();
    super.dispose();
  }

  void _save(String text) {
    final calls = int.tryParse(text.trim());
    if (calls != null) _set('runAiCalls', calls.clamp(1, 1000));
  }

  @override
  Widget build(BuildContext context) => SettingRow(
    title: 'AI calls per run',
    note: 'A run stops asking AI after this many calls.',
    control: SizedBox(
      width: 80,
      child: WField(
        controller: _calls,
        height: 28,
        radius: 8,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        formatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
        onChanged: _save,
        onSubmitted: (text) {
          _save(text);
          _calls.text = '${(_ai()['runAiCalls'] as num?)?.toInt() ?? 200}';
        },
      ),
    ),
  );
}

// ---------------------------------------------------------------- skills

/// The skills: the user's own, a way to add more from a link after reading
/// them, and the folder they live in.
class _Skills extends StatefulWidget {
  const _Skills({super.key});

  @override
  State<_Skills> createState() => _SkillsState();
}

class _SkillsState extends State<_Skills> {
  final _link = TextEditingController();
  ai.AiSkillsDto? _skills;

  /// Found at the link, waiting for the user to read and install them.
  List<ai.AiFoundSkillDto> _found = const [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _link.dispose();
    ai.aiSkillCancel();
    super.dispose();
  }

  void _load() {
    try {
      _skills = ai.aiSkills();
    } on Object {
      _skills = null;
    }
  }

  Future<void> _find() async {
    final link = _link.text.trim();
    if (_busy || link.isEmpty) return;
    setState(() {
      _busy = true;
      _found = const [];
    });
    var found = const <ai.AiFoundSkillDto>[];
    Said? said;
    try {
      found = await ai.aiSkillFind(link: link);
    } on Object catch (e) {
      said = (false, sayError(e));
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _found = found;
    });
    if (said != null) core.notes.show(said.$2, bad: !said.$1);
  }

  void _install() {
    Said said;
    try {
      final names = ai.aiSkillInstall();
      _link.clear();
      _found = const [];
      said = (true, 'Installed ${names.join(', ')}. Agents read them from their next job.');
    } on Object catch (e) {
      said = (false, sayError(e));
    }
    setState(_load);
    core.notes.show(said.$2, bad: !said.$1);
  }

  void _remove(String name) {
    Said said;
    try {
      ai.aiSkillRemove(name: name);
      said = (true, 'Moved $name to the trash.');
    } on Object catch (e) {
      said = (false, sayError(e));
    }
    setState(_load);
    core.notes.show(said.$2, bad: !said.$1);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final own = _skills?.own ?? const <ai.AiSkillDto>[];
    final yours = switch (own.length) {
      0 => 'None are yours yet.',
      1 => '1 is yours.',
      final n => '$n are yours.',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 11, 12, 10),
          child: Text('${_skills?.builtIn ?? 0} come with Somme. $yours', style: t.caption.copyWith(color: t.tx)),
        ),
        for (final skill in own) ...[
          const Padding(padding: EdgeInsets.only(left: 12), child: ThinLine()),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
            child: Row(
              children: [
                AppIcon(LucideIcons300.bookOpen, size: 15, color: t.t2),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(skill.name, style: t.body.copyWith(height: 1.25, fontWeight: FontWeight.w500)),
                      const SizedBox(height: 2),
                      Text(skill.description, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
                    ],
                  ),
                ),
                WIconButton(icon: LucideIcons300.x, label: 'Move to the trash', size: 26, iconSize: 14, onTap: () => _remove(skill.name)),
              ],
            ),
          ),
        ],
        const ThinLine(),
        Padding(
          padding: formPad,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: setField(_link, hint: 'A GitHub or skills.sh link, or owner/repo', onSubmitted: (_) => _find()),
                  ),
                  const SizedBox(width: 8),
                  SetButton('Find', onTap: _busy ? null : _find),
                  const SizedBox(width: 8),
                  SetButton(
                    'Open folder',
                    quiet: true,
                    onTap: () {
                      try {
                        launchUrl(Uri.directory(ai.aiSkillsFolder()));
                      } on Object catch (e) {
                        core.notes.show(sayError(e), bad: true);
                      }
                    },
                  ),
                  if (_busy) const Padding(padding: EdgeInsets.only(left: 9), child: Busy()),
                ],
              ),
              if (_found.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: t.f1, borderRadius: rounded(9)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          "Read them before you install. A skill steers every agent that reads it: it should never tell an agent to send your data somewhere, or run things you don't expect.",
                          style: t.body.copyWith(height: 1.45),
                        ),
                        for (final (i, skill) in _found.indexed) ...[
                          const SizedBox(height: 12),
                          Text.rich(
                            TextSpan(
                              text: skill.name,
                              children: [
                                TextSpan(
                                  text: '   ${skill.files == 1 ? '1 file' : '${skill.files} files'}, from ${skill.from}',
                                  style: t.caption.copyWith(fontWeight: FontWeight.w400),
                                ),
                              ],
                            ),
                            style: t.body.copyWith(fontWeight: FontWeight.w500),
                          ),
                          const SizedBox(height: 2),
                          Text(skill.description, style: t.caption.copyWith(height: 1.4)),
                          if (i < 5) ...[
                            const SizedBox(height: 6),
                            Container(
                              padding: const EdgeInsets.fromLTRB(9, 7, 9, 7),
                              decoration: BoxDecoration(color: t.card, borderRadius: rounded(7)),
                              child: Text(
                                skill.shown,
                                style: t.code.copyWith(fontSize: 11 * t.uiScale, height: 1.45, color: t.t2),
                              ),
                            ),
                          ],
                        ],
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            SetButton(
                              'Cancel',
                              quiet: true,
                              onTap: () {
                                ai.aiSkillCancel();
                                setState(() => _found = const []);
                              },
                            ),
                            const SizedBox(width: 8),
                            SetButton(_found.length == 1 ? 'Install' : 'Install all ${_found.length}', primary: true, onTap: _install),
                          ],
                        ),
                      ],
                    ),
                  ).rise(),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
