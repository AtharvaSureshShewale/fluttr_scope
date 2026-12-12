import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import '../../model/category.dart';
import '../../model/finding.dart';
import '../../model/severity.dart';
import '../rule.dart';

/// Flags bare calls to `print(...)`, which are easy to leave in by accident
/// and produce no useful output in a release build.
///
/// A `print` inside `if (kDebugMode) ...` (or `if (kDebugMode && ...)`) is
/// skipped, as Dart's own `avoid_print` lint does: it never runs in a
/// release build. The `else` branch, `!kDebugMode` and `kDebugMode || ...`
/// can run in release, so those are still flagged.
class AvoidPrintRule extends StaticRule {
  @override
  String get id => 'avoid_print';

  @override
  Category get category => Category.style;

  @override
  List<Finding> check(ResolvedUnitResult unit, RuleContext context) {
    final findings = <Finding>[];
    unit.unit.accept(_Visitor((node) {
      findings.add(Finding(
        ruleId: id,
        category: Category.style,
        severity: Severity.info,
        message: 'Avoid `print` calls; use a logger instead.',
        location: locationOf(unit, node, context),
      ));
    }));
    return findings;
  }
}

class _Visitor extends RecursiveAstVisitor<void> {
  final void Function(MethodInvocation node) onMatch;

  _Visitor(this.onMatch);

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.target == null &&
        node.methodName.name == 'print' &&
        !_isInsideDebugModeGuard(node)) {
      onMatch(node);
    }
    super.visitMethodInvocation(node);
  }

  /// Whether [node] is in the `then` branch of an `if` whose condition is
  /// true only in debug builds.
  static bool _isInsideDebugModeGuard(AstNode node) {
    AstNode child = node;
    for (var parent = node.parent; parent != null; parent = parent.parent) {
      if (parent is IfStatement &&
          identical(parent.thenStatement, child) &&
          _isDebugModeCheck(parent.expression)) {
        return true;
      }
      child = parent;
    }
    return false;
  }

  static bool _isDebugModeCheck(Expression condition) {
    final e = condition.unParenthesized;
    if (e is SimpleIdentifier) return e.name == 'kDebugMode';
    if (e is PrefixedIdentifier) return e.identifier.name == 'kDebugMode';
    if (e is BinaryExpression && e.operator.lexeme == '&&') {
      return _isDebugModeCheck(e.leftOperand) || _isDebugModeCheck(e.rightOperand);
    }
    return false;
  }
}
