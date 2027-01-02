import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../src/rust/api/data.dart' as data;
import '../theme/tokens.dart';
import 'app_icon.dart';

/// `#RRGGBB` to a color. Null when it is not one.
Color? parseHex(String? text) {
  if (text == null) return null;
  final hex = text.trim().replaceFirst('#', '');
  if (hex.length != 6) return null;
  final value = int.tryParse(hex, radix: 16);
  return value == null ? null : Color(0xFF000000 | value);
}

/// The logo of the system a host runs, or a plain server until the first
/// login has found out. Its color is the host's own, else the system's.
/// What a host is reached with.
extension HostProtocol on data.HostDto {
  /// FTP or FTPS: files only, no terminal.
  bool get isFtp => protocol != 'ssh';

  /// FTPS, plain FTP, or SSH, as people name them.
  String get protocolName => switch (protocol) {
    'ftp' => 'FTP',
    'ftps' || 'ftps-implicit' => 'FTPS',
    _ => 'SSH',
  };
}

class HostGlyph extends StatelessWidget {
  const HostGlyph(this.host, {super.key, this.size = 16, this.color, this.plain});
  final data.HostDto host;
  final double size;

  /// Used in place of the host's or the system's color.
  final Color? color;

  /// The color of the plain server, and of logos with no color of their own.
  final Color? plain;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final system = host.system;
    final own = color ?? parseHex(host.color);
    // An FTP server: a folder that goes both ways, not a machine to log in to.
    if (host.isFtp) return AppIcon(LucideIcons300.folderSync, size: size, color: own ?? plain ?? t.t2);
    if (system == null) return AppIcon(LucideIcons300.server, size: size, color: own ?? plain ?? t.t2);
    final brand = host.systemColor;
    final tint = own ?? (brand == null ? (plain ?? t.tx) : Color(0xFF000000 | brand));
    return SvgPicture.asset('assets/os/$system.svg', width: size, height: size, colorFilter: ColorFilter.mode(tint, BlendMode.srcIn));
  }
}

/// A host's logo on the small square tile used in lists.
class HostTile extends StatelessWidget {
  const HostTile(this.host, {super.key, this.size = 36, this.strong = false});
  final data.HostDto host;
  final double size;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: t.f2, borderRadius: rounded(size * .275)),
      child: HostGlyph(host, size: size * .46, plain: strong ? t.tx : t.t2),
    );
  }
}
