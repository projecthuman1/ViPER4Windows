// STAND-IN (replaced at the merge)
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';

enum MagicTool {
  finish,
  newIdea,
  smallChange,
  harder,
  calmer,
  fillGap,
  fixNotes,
  sameInAll,
}

extension ZaagEditorMagic on ZaagEditorController {
  String? whyNotMagic(MagicTool t, {int? fallback}) => null;
  void makeHarder({int? fallback}) => nudgePartKickDb(1);
  void makeCalmer({int? fallback}) => nudgePartKickDb(-1);
  void smallChange({int? fallback}) => rerollSelection();
  void fillGap({int? fallback}) {}
  void sameInAllDrops({int? fallback}) =>
      copyKicksToOtherDrops(fallback: fallback);
  void finishTheRest({int? fallback}) => autoComplete();
}
