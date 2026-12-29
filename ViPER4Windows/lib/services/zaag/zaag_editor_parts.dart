// STAND-IN (replaced at the merge)
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';

extension ZaagEditorParts on ZaagEditorController {
  bool get canMoveParts => true;
  String? get whyNoMove => null;
  void movePart(Part p, int to) {}
  void duplicatePart(Part p) {}
  void removePart(Part p) {}
  bool get orderChanged => false;
}
