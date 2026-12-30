import 'package:flutter/services.dart';

/// Long-side / short-side ratio at or above which a screen is treated as a
/// tall phone display where landscape adds no useful layout space.
///
/// Modern phones are >= 16:9 (~1.78), while tablets (4:3 ~1.33, 16:10 = 1.6)
/// and unfolded foldables stay below the threshold and keep landscape support.
const double kPhoneAspectRatioThreshold = 1.7;

/// Returns true when [size] has a tall phone-like aspect ratio, so the app
/// should stay locked to portrait instead of supporting landscape.
bool shouldLockPortraitForSize(Size size) {
  if (size.width <= 0 || size.height <= 0) return false;
  final longSide = size.width >= size.height ? size.width : size.height;
  final shortSide = size.width >= size.height ? size.height : size.width;
  return longSide / shortSide >= kPhoneAspectRatioThreshold;
}

/// Preferred orientations for a mobile screen of [size].
///
/// Tall phones only need portrait; wider, near-square screens (tablets,
/// unfolded foldables and desktop-sized windows) support every orientation.
List<DeviceOrientation> preferredOrientationsForSize(Size size) {
  if (shouldLockPortraitForSize(size)) {
    return const <DeviceOrientation>[DeviceOrientation.portraitUp];
  }
  return DeviceOrientation.values;
}
