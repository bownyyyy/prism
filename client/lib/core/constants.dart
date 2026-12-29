/// Shared protocol limits. UI breakpoints and dimensions live in design_system.
abstract final class PrismConstants {
  static const String appName = 'Prism';
  static const String version = '2.2.0';
  static const int build = 20200;
  static const String mainConversationId = 'prism:main';
  static const Duration connectionTimeout = Duration(seconds: 15);
  static const int desktopPageSize = 150;
  static const int mobilePageSize = 600;
  static const int maxIdLength = 190;
}
