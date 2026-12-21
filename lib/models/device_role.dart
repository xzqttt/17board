import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

enum DeviceRole {
  tablet,
  phone,
  desktop;

  bool get isViewFirst => this == DeviceRole.phone;
  bool get isKeyboardMouseFirst => this == DeviceRole.desktop;
  bool get isHandwritingFirst => this == DeviceRole.tablet;
}

DeviceRole detectDeviceRole(
  BuildContext context, {
  TargetPlatform? platformOverride,
  ui.Size? sizeOverride,
}) {
  final platform = platformOverride ?? defaultTargetPlatform;
  if (platform == TargetPlatform.macOS ||
      platform == TargetPlatform.windows ||
      platform == TargetPlatform.linux) {
    return DeviceRole.desktop;
  }
  final size = sizeOverride ?? MediaQuery.sizeOf(context);
  return size.shortestSide < 600 ? DeviceRole.phone : DeviceRole.tablet;
}
