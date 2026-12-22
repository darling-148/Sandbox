import 'package:get/get.dart';
import '../pages/main/main_page.dart';
import '../pages/lua/lua_preview_page.dart';
import '../pages/settings/privacy_consent_page.dart';

class AppRoutes {
  static const String main = '/main';
  static const String luaPreview = '/lua-preview';
  static const String privacyConsent = '/privacy-consent';

  static final routes = [
    GetPage(name: main, page: () => const MainPage()),
    GetPage(
      name: privacyConsent,
      page: () => const PrivacyConsentPage(),
      transition: Transition.fadeIn,
    ),
    GetPage(
      name: luaPreview,
      page: () => const LuaPreviewPage(),
      transition: Transition.fadeIn,
    ),
  ];
}
