import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/pages/kick_designer_shape.dart';
import 'package:viper4windows/pages/kick_designer_side.dart' show KickThumb;
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_pack.dart';
import 'package:viper4windows/services/zaag/zaag_design_registry.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/ui_kit.dart';

// The editor's window for picking one of the user's kicks: for the kicks that
// are selected on the timeline, or for a whole part.

/// What was picked. [name]: the kick or collection ([ownStyleName]); [kick]:
/// the kick itself, or the one to show for a collection. [asMade]: as long as
/// it was made (on a kick), in its own rhythm (on a part).
typedef MinePick = ({String name, KickDesign kick, bool asMade});

/// Lets the user pick from [c]'s [ZaagOwnKicks.ownChoices]; null: not now.
/// [onHear] plays what is clicked, [onDesigner] opens the kick designer.
Future<MinePick?> pickMyKick(
  BuildContext context,
  ZaagEditorController c, {
  required bool part,
  required void Function(KickDesign kick, bool asMade) onHear,
  required VoidCallback onDesigner,
}) => showDialog<MinePick>(
  context: context,
  barrierDismissible: true,
  builder: (_) =>
      _MyKicks(c: c, part: part, onHear: onHear, onDesigner: onDesigner),
);

/// The colour of the user's kick or collection [name].
Color ownColor(String name) =>
    switch (DesignRegistry.own(name)?.flavors.first) {
      final DesignFlavor f => kickColor(f.place(0).base),
      _ => kOtherKickColor,
    };

class _MyKicks extends StatefulWidget {
  final ZaagEditorController c;
  final bool part;
  final void Function(KickDesign kick, bool asMade) onHear;
  final VoidCallback onDesigner;
  const _MyKicks({
    required this.c,
    required this.part,
    required this.onHear,
    required this.onDesigner,
  });

  @override
  State<_MyKicks> createState() => _MyKicksState();
}

class _MyKicksState extends State<_MyKicks> {
  final _search = TextEditingController();
  String? _name; // the choice that is on
  KickDesign? _kick; // the kick of it (of a collection: the place's)
  bool _asMade = false;

  ZaagEditorController get c => widget.c;

  @override
  void initState() {
    super.initState();
    c.designs.load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _take(String name, KickDesign kick) {
    setState(() {
      _name = name;
      _kick = kick;
    });
    widget.onHear(kick, _asMade);
  }

  void _use() {
    if (_name == null || _kick == null) return;
    Navigator.pop<MinePick>(context, (
      name: _name!,
      kick: _kick!,
      asMade: _asMade,
    ));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c.designs,
    builder: (context, _) => Center(
      child: Container(
        key: const ValueKey('zaag-mine'),
        constraints: const BoxConstraints(maxWidth: 780, maxHeight: 620),
        margin: const EdgeInsets.all(24),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFF7A66D0)),
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF38246F), Color(0xFF1B1245)],
          ),
          boxShadow: const [
            BoxShadow(color: Color(0x99000000), blurRadius: 40),
          ],
        ),
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: AppColors.enabledText, fontSize: 14),
          child: _content(),
        ),
      ),
    ),
  );

  Widget _content() {
    final all = c.ownChoices;
    final words = _search.text.trim().toLowerCase().split(RegExp(r'\s+'));
    final found = [
      for (final x in all)
        if (words.every(
          '${x.label} ${x.main.base.style} '
                  '${x.pack == null ? '' : 'collection'}'
              .toLowerCase()
              .contains,
        ))
          x,
    ];
    final on = found.where((x) => x.name == _name).firstOrNull;
    final problem = c.designs.problem;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon3D('drum', size: 34),
            const SizedBox(width: 10),
            Text(
              widget.part ? 'My kicks for this part' : 'Use my kick',
              style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          widget.part
              ? 'Every kick of ${c.selectionTitle} plays it. Click one to '
                    'hear it.'
              : 'Click one to hear it on the note of the kick you picked.',
          style: const TextStyle(fontSize: 13, color: AppColors.subtitleText),
        ),
        if (problem != null) ...[
          const SizedBox(height: 8),
          Text(problem, style: const TextStyle(color: Color(0xFFFFB74D))),
        ],
        const SizedBox(height: 14),
        if (all.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 34),
            child: Center(
              child: Column(
                children: [
                  Icon3D('sparkles', size: 64),
                  SizedBox(height: 10),
                  Text(
                    'Your saved kicks will live here.',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Make your first one in the Kick designer.',
                    style: TextStyle(color: AppColors.subtitleText),
                  ),
                ],
              ),
            ),
          )
        else ...[
          if (all.length > 8) ...[
            TextBox(
              key: const ValueKey('zaag-mine-search'),
              controller: _search,
              placeholder: 'Search',
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 10),
          ],
          Flexible(
            child: found.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: Text('Nothing with that name.')),
                  )
                : SingleChildScrollView(
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [for (final x in found) _tile(x)],
                    ),
                  ),
          ),
          if (!widget.part) ?_places(on),
          const SizedBox(height: 14),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(widget.part ? 'Rhythm:' : 'How long:'),
              const SizedBox(width: 4),
              _way(false, 'As it is here'),

              _way(
                true,
                widget.part
                    ? 'The kick\'s own'
                    : _kick == null
                    ? 'The whole kick'
                    : 'The whole kick (${beatsText(_kick!.beats)})',
              ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 10,
          children: [
            // (All the way across, so that they stand on the right.)
            const SizedBox(width: double.infinity),
            GradientButton(
              key: const ValueKey('zaag-mine-new'),
              label: all.isEmpty ? 'Open the Kick designer' : 'Make a new kick',
              colors: AppColors.actionGradient,
              onPressed: () {
                Navigator.pop(context);
                widget.onDesigner();
              },
            ),
            Button(
              onPressed: () => Navigator.pop(context),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                child: Text('Not now'),
              ),
            ),
            if (all.isNotEmpty)
              GradientButton(
                key: const ValueKey('zaag-mine-use'),
                label: 'Use it',
                colors: AppColors.goGradient,
                onPressed: on == null ? null : _use,
              ),
          ],
        ),
      ],
    );
  }

  Widget _way(bool asMade, String text) => ToggleButton(
    key: ValueKey('zaag-mine-${asMade ? 'whole' : 'here'}'),
    checked: _asMade == asMade,
    onChanged: (_) {
      setState(() => _asMade = asMade);
      if (_kick case final k?) widget.onHear(k, asMade);
    },
    child: Text(text),
  );

  Widget _tile(OwnChoice x) {
    final many = x.pack?.kicks.nonNulls.length ?? 0;
    return _Tile(
      key: ValueKey('zaag-mine-${x.name}'),
      kick: x.main,
      title: x.label,
      under: x.state == OwnState.onlyHere
          ? 'Only in this edit'
          : x.state == OwnState.changed
          ? 'As it is in this edit'
          : x.pack != null
          ? 'Collection, $many kick${many == 1 ? '' : 's'}'
          : beatsText(x.main.beats),
      on: x.name == _name,
      pack: x.pack != null,
      onTap: () => _take(x.name, x.main),
    );
  }

  /// The kicks of a collection by their jobs.
  Widget? _places(OwnChoice? x) {
    final p = x?.pack;
    if (p == null) return null;
    final lib = c.designs.library;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Which one of ${x!.label}?'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final job in KickJob.values)
                if (switch (p[job]) {
                      null => null,
                      final id => lib.kick(id) ?? DesignRegistry.kick(id),
                    }
                    case final k?)
                  _Tile(
                    key: ValueKey('zaag-mine-place-${job.name}'),
                    kick: k,
                    title: k.name,
                    under: job.label,
                    on: _kick?.id == k.id,
                    small: true,
                    onTap: () => _take(x.name, k),
                  ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  final KickDesign kick;
  final String title, under;
  final bool on, small, pack;
  final VoidCallback onTap;
  const _Tile({
    super.key,
    required this.kick,
    required this.title,
    required this.under,
    required this.on,
    required this.onTap,
    this.small = false,
    this.pack = false,
  });

  @override
  Widget build(BuildContext context) {
    final w = small ? 112.0 : 136.0;
    return Bouncy(
      child: HoverButton(
        onPressed: onTap,
        builder: (context, states) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: w,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: on || states.isFocused
                  ? const Color(0xFFFF8BE0)
                  : const Color(0x557A66D0),
              width: 1.4,
            ),
            gradient: on
                ? const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF7B2A86), Color(0xFF4B1F70)],
                  )
                : null,
            color: on
                ? null
                : states.isHovered
                ? const Color(0x3DFFFFFF)
                : const Color(0x22FFFFFF),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: KickThumb(
                      kick,
                      width: double.infinity,
                      height: small ? 26 : 34,
                    ),
                  ),
                  if (pack) ...[
                    const SizedBox(width: 6),
                    const Icon3D('layers', size: 20),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Text(
                under,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.subtitleText,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
