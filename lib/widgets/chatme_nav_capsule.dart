import 'package:flutter/material.dart';

import '../core/theme/chatme_colors.dart';
import 'chatme_glass_edge.dart';

class ChatmeNavCapsuleItem {
  const ChatmeNavCapsuleItem({
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });

  final String label;
  final Widget icon;
  final Widget selectedIcon;
}

/// How much room the floating navigation capsule takes at the bottom of the
/// main screen. Tabs read it to keep their last item above the capsule. Outside
/// the main screen there is no capsule, so everything reads zero.
class ChatmeNavInset extends InheritedWidget {
  const ChatmeNavInset({
    super.key,
    required this.bottom,
    required this.fabLift,
    required super.child,
  });

  final double bottom;
  final double fabLift;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatmeNavInset>()?.bottom ??
      0;

  static double fabLiftOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatmeNavInset>()?.fabLift ??
      0;

  @override
  bool updateShouldNotify(ChatmeNavInset oldWidget) =>
      oldWidget.bottom != bottom || oldWidget.fabLift != fabLift;
}

/// Floating pill navigation with icons only. The label shows as a tooltip on
/// long press and is kept for screen readers.
class ChatmeNavCapsule extends StatelessWidget {
  const ChatmeNavCapsule({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
  });

  static const double height = 64;
  static const double maxWidth = 360;
  static const double sideMargin = 24;
  static const double bottomGap = 12;
  static const double listGap = 12;
  static const double iconSize = 28;
  static const double indicatorWidth = 56;
  static const double indicatorHeight = 44;
  static const int scrimAlpha = 180;

  static double get footprint => height + bottomGap;

  static double reserveFor(double systemBottom) =>
      footprint + listGap + systemBottom;

  final List<ChatmeNavCapsuleItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: sideMargin),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: maxWidth),
          child: Container(
            key: const ValueKey('chatme-nav-capsule'),
            height: height,
            decoration: BoxDecoration(
              color: ChatmeColors.surfaceMenu,
              borderRadius: BorderRadius.circular(height / 2),
              border: Border.all(
                color: ChatmeColors.borderSubtle,
                width: ChatmeGlassEdge.hairlineWidth,
              ),
            ),
            child: Row(
              children: [
                for (var i = 0; i < items.length; i++)
                  Expanded(
                    child: _NavItem(
                      index: i,
                      item: items[i],
                      selected: i == selectedIndex,
                      onTap: () => onSelected(i),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.index,
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final int index;
  final ChatmeNavCapsuleItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: item.label,
      excludeFromSemantics: true,
      child: Semantics(
        key: ValueKey('chatme-nav-semantics-$index'),
        button: true,
        selected: selected,
        label: item.label,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: ValueKey('chatme-nav-item-$index'),
            customBorder: const StadiumBorder(),
            overlayColor: const WidgetStatePropertyAll<Color?>(
              Colors.transparent,
            ),
            splashFactory: NoSplash.splashFactory,
            onTap: onTap,
            child: Center(
              child: Container(
                key: selected ? ValueKey('chatme-nav-indicator-$index') : null,
                width: ChatmeNavCapsule.indicatorWidth,
                height: ChatmeNavCapsule.indicatorHeight,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected
                      ? ChatmeColors.navIndicator
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(
                    ChatmeNavCapsule.indicatorHeight / 2,
                  ),
                ),
                child: selected ? item.selectedIcon : item.icon,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
