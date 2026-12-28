import 'package:material_ui/material_ui.dart';

/// Marks a subtree drawn on `surfaceRaised`, where a field or a chosen row in
/// their usual raised tone would vanish into the ground.
class RaisedGround extends InheritedWidget {
  const RaisedGround({required super.child, super.key});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RaisedGround>() != null;

  @override
  bool updateShouldNotify(RaisedGround oldWidget) => false;
}

/// Marks a subtree drawn on a card's `surface`, so a field there takes a
/// step above the card rather than drawing a card of its own.
class CardGround extends InheritedWidget {
  const CardGround({required super.child, super.key});

  @override
  bool updateShouldNotify(CardGround oldWidget) => false;
}

enum Ground { page, card, raised }

/// The nearer of the two marks: a card in a dialog stands on its own ground.
Ground groundOf(BuildContext context) {
  final raised = context
      .getElementForInheritedWidgetOfExactType<RaisedGround>()
      ?.depth;
  final card = context
      .getElementForInheritedWidgetOfExactType<CardGround>()
      ?.depth;
  return switch ((raised, card)) {
    (null, null) => Ground.page,
    (final int _, null) => Ground.raised,
    (null, final int _) => Ground.card,
    (final int raised?, final int card?) =>
      card > raised ? Ground.card : Ground.raised,
  };
}
