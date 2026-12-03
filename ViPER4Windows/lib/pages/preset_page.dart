import 'package:file_picker/file_picker.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:provider/provider.dart';
import 'package:viper4windows/l10n/app_localizations.dart';
import 'package:viper4windows/models/viper_state.dart';
import 'package:viper4windows/models/starter_presets.dart';
import 'dart:io';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/auto_preset_card.dart';

class PresetPage extends StatefulWidget {
  const PresetPage({super.key});

  @override
  State<PresetPage> createState() => _PresetPageState();
}

class _PresetPageState extends State<PresetPage> {
  final TextEditingController _nameController = TextEditingController();

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _showRenameDialog(ViperState state, S l, String oldName) {
    final controller = TextEditingController(text: oldName);
    showDialog(
      context: context,
      builder: (ctx) => ContentDialog(
        constraints: const BoxConstraints(maxWidth: 360, maxHeight: 200),
        title: Text(l.deviceRenameTitle),
        content: TextBox(
          controller: controller,
          placeholder: l.presetName,
          autofocus: true,
        ),
        actions: [
          Button(child: Text(l.cancel), onPressed: () => Navigator.pop(ctx)),
          FilledButton(
            onPressed: () {
              final newName = controller.text.trim();
              if (newName.isNotEmpty && newName != oldName) {
                state.renamePreset(oldName, newName);
              }
              Navigator.pop(ctx);
            },
            child: Text(l.save),
          ),
        ],
      ),
    );
  }

  void _confirmUpdate(ViperState state, S l, String name) {
    showDialog(
      context: context,
      builder: (ctx) => ContentDialog(
        constraints: const BoxConstraints(maxWidth: 360, maxHeight: 200),
        title: Text(l.presetUpdateTitle),
        content: Text(l.presetUpdateConfirm(name)),
        actions: [
          Button(child: Text(l.cancel), onPressed: () => Navigator.pop(ctx)),
          FilledButton(
            onPressed: () {
              state.savePreset(name);
              Navigator.pop(ctx);
            },
            child: Text(l.update),
          ),
        ],
      ),
    );
  }

  void _confirmLoad(ViperState state, S l, String name) {
    showDialog(
      context: context,
      builder: (ctx) => ContentDialog(
        constraints: const BoxConstraints(maxWidth: 360, maxHeight: 200),
        title: Text(l.presetLoadTitle),
        content: Text(l.presetLoadConfirm(name)),
        actions: [
          Button(child: Text(l.cancel), onPressed: () => Navigator.pop(ctx)),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              final result = state.loadPreset(name);
              if (result >= 0) {
                final target = result == 1 ? l.speaker : l.headphone;
                displayInfoBar(
                  context,
                  builder: (ctx, close) => InfoBar(
                    title: Text(l.presetLoadedTo(name, target)),
                    severity: InfoBarSeverity.success,
                    action: IconButton(
                      icon: const Icon(FluentIcons.clear),
                      onPressed: close,
                    ),
                  ),
                );
              }
            },
            child: Text(l.load),
          ),
        ],
      ),
    );
  }

  void _confirmDelete(ViperState state, S l, String name) {
    showDialog(
      context: context,
      builder: (ctx) => ContentDialog(
        constraints: const BoxConstraints(maxWidth: 360, maxHeight: 200),
        title: Text(l.presetDeleteTitle),
        content: Text(l.presetDeleteConfirm(name)),
        actions: [
          Button(child: Text(l.cancel), onPressed: () => Navigator.pop(ctx)),
          FilledButton(
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.all(const Color(0xFFCF6679)),
            ),
            onPressed: () {
              Navigator.pop(ctx);
              state.deletePreset(name);
            },
            child: Text(l.delete),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ViperState>();
    final l = S.of(context)!;
    // Wave C single-mode UI: the per-preset mode badge from v1 is gone
    // (presets are single-mode v2 documents); the menu-bar icon /
    // status badge in app.dart still shows headphone-vs-speaker.
    final modeLabel = state.isCurrentDeviceHeadphone ? l.headphone : l.speaker;

    return ScaffoldPage.scrollable(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          l.pagePresets,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: AppColors.accent,
          ),
        ),
        const SizedBox(height: 16),
        Container(
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.cardBackground,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.accent.withValues(alpha: 0.3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    l.saveCurrentSettings,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.enabledText,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.accent.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      modeLabel,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppColors.accent,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextBox(
                      controller: _nameController,
                      placeholder: l.presetName,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.enabledText,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () {
                      final name = _nameController.text.trim();
                      if (name.isEmpty) return;
                      state.savePreset(name);
                      _nameController.clear();
                    },
                    child: Text(l.save),
                  ),
                  const SizedBox(width: 8),
                  Button(
                    onPressed: () async {
                      final files = await FilePicker.pickFiles(
                        dialogTitle: l.importPreset,
                        type: FileType.custom,
                        allowedExtensions: ['json'],
                      );
                      for (final file in files) {
                        if (file.path != null) state.importPreset(file.path!);
                      }
                    },
                    child: Text(l.importBtn),
                  ),
                ],
              ),
            ],
          ),
        ),
        _buildStarterSection(state),
        const AutoPresetCard(),
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: AppColors.cardBackground,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: Expander(
            initiallyExpanded: true,
            header: Text(
              l.navPresets,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.enabledText,
              ),
            ),
            content: state.presetFiles.isEmpty
                ? Text(
                    l.selectPreset,
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.disabledText,
                    ),
                  )
                : Column(
                    children: [
                      for (final preset in state.presetFiles)
                        _buildPresetCard(state, l, preset),
                    ],
                  ),
          ),
        ),
      ],
    );
  }

  void _toast(String title, {bool error = false}) {
    displayInfoBar(
      context,
      builder: (ctx, close) => InfoBar(
        title: Text(title),
        severity: error ? InfoBarSeverity.error : InfoBarSeverity.success,
        action: IconButton(
          icon: const Icon(FluentIcons.clear),
          onPressed: close,
        ),
      ),
    );
  }

  String _freeName(ViperState state, String base) {
    if (!state.presetFiles.contains(base)) return base;
    for (var i = 2; ; i++) {
      final n = '$base ($i)';
      if (!state.presetFiles.contains(n)) return n;
    }
  }

  void _duplicate(ViperState state, String name) {
    final doc = state.presetDocument(name);
    if (doc == null) return;
    final copy = _freeName(state, '$name copy');
    state.savePresetDocument(copy, doc);
    _toast('Saved as "$copy".');
  }

  Future<void> _exportPreset(ViperState state, String name) async {
    try {
      final bytes = await File(state.presetFilePath(name)).readAsBytes();
      final uri = await FilePicker.saveFile(
        dialogTitle: 'Export preset',
        fileName: '$name.json',
        bytes: bytes,
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (uri != null && mounted) _toast('Preset exported.');
    } catch (e) {
      if (mounted) _toast('Export failed: $e', error: true);
    }
  }

  Widget _effectsLine(List<String> effects) => Text(
    effects.isEmpty ? 'All effects off' : effects.join(' · '),
    style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
    overflow: TextOverflow.ellipsis,
    maxLines: 2,
  );

  Widget _activeBadge() => Container(
    margin: const EdgeInsets.only(left: 8),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: const Color(0xFF00E676).withValues(alpha: 0.15),
      borderRadius: BorderRadius.circular(4),
    ),
    child: const Text(
      'Active',
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w700,
        color: Color(0xFF00E676),
      ),
    ),
  );

  Widget _presetTitle(ViperState state, String name) {
    final doc = state.presetDocument(name);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                name,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: AppColors.enabledText,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (state.activePresetName == name) _activeBadge(),
          ],
        ),
        if (doc != null) ...[
          const SizedBox(height: 2),
          _effectsLine(enabledEffects(doc)),
        ],
      ],
    );
  }

  Widget _buildStarterSection(ViperState state) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.cardBackground,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Starter presets',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.enabledText,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Good starting points. Apply one, then fine-tune it and save it '
            'as your own. Your volume and limiter stay as they are.',
            style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [for (final p in starterPresets) _starterCard(state, p)],
          ),
        ],
      ),
    );
  }

  Widget _starterCard(ViperState state, StarterPreset p) {
    final active = state.activePresetName == p.name;
    return Container(
      width: 250,
      height: 150,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF0F1A33),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: active ? const Color(0xFF00E676) : AppColors.cardBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                p.name,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.enabledText,
                ),
              ),
              if (active) _activeBadge(),
            ],
          ),
          const SizedBox(height: 4),
          Expanded(
            child: Text(
              p.description,
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.subtitleText,
              ),
              overflow: TextOverflow.fade,
            ),
          ),
          _effectsLine(enabledEffects(p.settings)),
          const SizedBox(height: 8),
          Row(
            children: [
              FilledButton(
                onPressed: () {
                  state.applyNamedPreset(p.name);
                  _toast('${p.name} applied.');
                },
                child: const Text('Apply'),
              ),
              const SizedBox(width: 6),
              Tooltip(
                message: 'Save a copy in your presets to change it',
                child: Button(
                  onPressed: () {
                    final n = _freeName(state, p.name);
                    state.savePresetDocument(
                      n,
                      p.document(state.active.out.toJson()),
                    );
                    _toast('Saved as "$n" in your presets.');
                  },
                  child: const Text('Keep a copy'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPresetCard(ViperState state, S l, String name) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.cardBackground,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Row(
        children: [
          Icon(
            FluentIcons.text_document_edit,
            size: 14,
            color: AppColors.subtitleText,
          ),
          const SizedBox(width: 10),
          Expanded(child: _presetTitle(state, name)),
          Tooltip(
            message: 'Duplicate',
            child: IconButton(
              icon: const Icon(
                FluentIcons.copy,
                size: 14,
                color: AppColors.subtitleText,
              ),
              onPressed: () => _duplicate(state, name),
            ),
          ),
          const SizedBox(width: 4),
          Tooltip(
            message: 'Export to a file',
            child: IconButton(
              icon: const Icon(
                FluentIcons.save,
                size: 14,
                color: AppColors.subtitleText,
              ),
              onPressed: () => _exportPreset(state, name),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            icon: const Icon(
              FluentIcons.edit,
              size: 14,
              color: AppColors.subtitleText,
            ),
            onPressed: () => _showRenameDialog(state, l, name),
          ),
          const SizedBox(width: 4),
          IconButton(
            icon: const Icon(
              FluentIcons.sync,
              size: 14,
              color: Color(0xFFB794F6),
            ),
            onPressed: () => _confirmUpdate(state, l, name),
          ),
          const SizedBox(width: 4),
          IconButton(
            icon: Icon(FluentIcons.download, size: 14, color: AppColors.accent),
            onPressed: () => _confirmLoad(state, l, name),
          ),
          const SizedBox(width: 4),
          IconButton(
            icon: const Icon(
              FluentIcons.delete,
              size: 14,
              color: Color(0xFFCF6679),
            ),
            onPressed: () => _confirmDelete(state, l, name),
          ),
        ],
      ),
    );
  }
}
