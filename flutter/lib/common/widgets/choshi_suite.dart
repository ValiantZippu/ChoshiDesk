import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_hbb/common/choshi_theme.dart';

/// Flat, monochrome primitives shared by the Windows shell and Android home.
///
/// The suite has no Material ink: hover is a quiet surface change and pressed
/// state is an inverted pill. Nothing here uses elevation, ripples or an accent
/// hue outside the active palette.
class ChoshiBrandMark extends StatelessWidget {
  const ChoshiBrandMark({Key? key, this.size = 28, this.color})
      : super(key: key);

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return SizedBox(
      width: size,
      height: size,
      child: SvgPicture.asset(
        'assets/choshi_mark.svg',
        fit: BoxFit.contain,
        colorFilter:
            ColorFilter.mode(color ?? palette.textPrimary, BlendMode.srcIn),
      ),
    );
  }
}

class ChoshiBrandLockup extends StatelessWidget {
  const ChoshiBrandLockup({
    Key? key,
    this.compact = false,
    this.subtitle = 'Second screen',
  }) : super(key: key);

  final bool compact;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ChoshiBrandMark(size: compact ? 30 : 38),
        const SizedBox(width: 10),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'ChoshiDesk',
              style: TextStyle(
                fontFamily: ChoshiFonts.ui,
                fontFamilyFallback: ChoshiFonts.fallback,
                fontSize: compact ? 14.5 : 18,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.2,
                color: palette.textPrimary,
              ),
            ),
            if (subtitle != null && subtitle!.isNotEmpty)
              Text(
                subtitle!,
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 1.1,
                  color: palette.textMuted,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class ChoshiSectionLabel extends StatelessWidget {
  const ChoshiSectionLabel(this.text, {Key? key, this.trailing})
      : super(key: key);

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: ChoshiFonts.ui,
              fontFamilyFallback: ChoshiFonts.fallback,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.1,
              color: palette.textPrimary,
            ),
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

class ChoshiHairline extends StatelessWidget {
  const ChoshiHairline({Key? key, this.indent = 0}) : super(key: key);

  final double indent;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Container(
      height: 1,
      margin: EdgeInsets.only(left: indent),
      color: palette.border,
    );
  }
}

class ChoshiCard extends StatelessWidget {
  const ChoshiCard({
    Key? key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.margin,
    this.fill,
    this.borderColor,
  }) : super(key: key);

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final Color? fill;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: fill ?? palette.surface,
        border: Border.all(color: borderColor ?? palette.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: child,
    );
  }
}

/// Text LED used for telemetry lines. System mono only.
class ChoshiMonoText extends StatelessWidget {
  const ChoshiMonoText(
    this.text, {
    Key? key,
    this.size = 11,
    this.color,
    this.letterSpacing = 0.2,
    this.maxLines = 1,
  }) : super(key: key);

  final String text;
  final double size;
  final Color? color;
  final double letterSpacing;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Text(
      text,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: size,
        height: 1.35,
        letterSpacing: letterSpacing,
        fontFamily: ChoshiFonts.mono,
        fontFamilyFallback: ChoshiFonts.monoFallback,
        color: color ?? palette.textMuted,
      ),
    );
  }
}

class ChoshiDot extends StatelessWidget {
  const ChoshiDot({
    Key? key,
    this.active = false,
    this.size = 6,
    this.color,
  }) : super(key: key);

  final bool active;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: active ? (color ?? palette.textPrimary) : palette.border,
      ),
    );
  }
}

class ChoshiPillButton extends StatefulWidget {
  const ChoshiPillButton({
    Key? key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.filled = false,
    this.enabled = true,
    this.danger = false,
    this.compact = false,
  }) : super(key: key);

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool filled;
  final bool enabled;
  final bool danger;
  final bool compact;

  @override
  State<ChoshiPillButton> createState() => _ChoshiPillButtonState();
}

class _ChoshiPillButtonState extends State<ChoshiPillButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    final enabled = widget.enabled && widget.onPressed != null;
    final dangerColor = widget.danger ? const Color(0xFFE26D6D) : null;
    final foreground = !enabled
        ? palette.textFaint
        : widget.filled
            ? palette.onAccent
            : dangerColor ?? palette.textPrimary;
    final background = !enabled
        ? palette.surfaceInteractive
        : widget.filled
            ? (_hover ? palette.textPrimary : palette.accent)
            : (_hover ? palette.surfaceInteractive : Colors.transparent);
    final border =
        widget.filled ? Colors.transparent : dangerColor ?? palette.border;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? widget.onPressed : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: EdgeInsets.symmetric(
            horizontal: widget.compact ? 10 : 15,
            vertical: widget.compact ? 6 : 9,
          ),
          decoration: BoxDecoration(
            color: background,
            border: Border.all(color: border),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null) ...[
                Icon(widget.icon,
                    size: widget.compact ? 12 : 14, color: foreground),
                const SizedBox(width: 7),
              ],
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: widget.compact ? 10.5 : 12,
                  letterSpacing: 0.7,
                  fontWeight: FontWeight.w500,
                  color: foreground,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ChoshiIconButton extends StatefulWidget {
  const ChoshiIconButton({
    Key? key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = 17,
    this.selected = false,
    this.color,
  }) : super(key: key);

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final bool selected;
  final Color? color;

  @override
  State<ChoshiIconButton> createState() => _ChoshiIconButtonState();
}

class _ChoshiIconButtonState extends State<ChoshiIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    final active = widget.selected || _hover;
    final button = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: widget.size + 18,
          height: widget.size + 18,
          decoration: BoxDecoration(
            color: active ? palette.surfaceInteractive : Colors.transparent,
            border:
                Border.all(color: active ? palette.border : Colors.transparent),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(
            widget.icon,
            size: widget.size,
            color: widget.color ??
                (active ? palette.textPrimary : palette.textSecondary),
          ),
        ),
      ),
    );
    if (widget.tooltip == null) return button;
    return Tooltip(message: widget.tooltip!, child: button);
  }
}

class ChoshiRailItem extends StatelessWidget {
  const ChoshiRailItem({
    Key? key,
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.onTap,
    this.badge,
  }) : super(key: key);

  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;
  final Widget? badge;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 44,
          height: 44,
          margin: const EdgeInsets.symmetric(vertical: 4),
          decoration: BoxDecoration(
            color: selected ? palette.textPrimary : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
                color: selected ? palette.textPrimary : palette.border),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(
                icon,
                size: 19,
                color: selected ? palette.onAccent : palette.textSecondary,
              ),
              if (badge != null) Positioned(top: 5, right: 5, child: badge!),
            ],
          ),
        ),
      ),
    );
  }
}

class ChoshiSidebarItem extends StatefulWidget {
  const ChoshiSidebarItem({
    Key? key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.trailing,
  }) : super(key: key);

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  State<ChoshiSidebarItem> createState() => _ChoshiSidebarItemState();
}

class _ChoshiSidebarItemState extends State<ChoshiSidebarItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    final active = widget.selected;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
          decoration: BoxDecoration(
            color: active
                ? palette.textPrimary
                : (_hover ? palette.surfaceInteractive : Colors.transparent),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(widget.icon,
                  size: 15,
                  color: active ? palette.onAccent : palette.textSecondary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    letterSpacing: 0.2,
                    color: active ? palette.onAccent : palette.textSecondary,
                  ),
                ),
              ),
              if (widget.trailing != null) widget.trailing!,
            ],
          ),
        ),
      ),
    );
  }
}

/// Segmented 2-state control used for Wired/Wi-Fi and Pen/Touch.
class ChoshiSegment extends StatelessWidget {
  const ChoshiSegment({
    Key? key,
    required this.left,
    required this.right,
    required this.leftSelected,
    required this.onChanged,
    this.leftIcon,
    this.rightIcon,
  }) : super(key: key);

  final String left;
  final String right;
  final bool leftSelected;
  final ValueChanged<bool> onChanged;
  final IconData? leftIcon;
  final IconData? rightIcon;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    Widget segment(
        String label, IconData? icon, bool active, VoidCallback tap) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            color: active ? palette.textPrimary : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon,
                    size: 12,
                    color: active ? palette.onAccent : palette.textMuted),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  letterSpacing: 0.9,
                  color: active ? palette.onAccent : palette.textMuted,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        border: Border.all(color: palette.border),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          segment(left, leftIcon, leftSelected, () => onChanged(true)),
          segment(right, rightIcon, !leftSelected, () => onChanged(false)),
        ],
      ),
    );
  }
}
