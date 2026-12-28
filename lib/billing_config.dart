import 'package:url_launcher/url_launcher.dart';

/// Single source of truth for Stripe checkout links.
///
/// IMPORTANT: verify in the Stripe dashboard that each link matches its
/// product/price before going live. The Pro and Lifetime links were
/// labeled inconsistently between files; the URLs below are the ones
/// the live app was using, with the labels the live app showed.
class BillingConfig {
  static const String proMonthlyUrl =
      'https://buy.stripe.com/7sYeVdcKZbscbhg4T7cbC01';
  static const String lifetimeUrl =
      'https://buy.stripe.com/eVqcN5dP39k44SSbhvcbC02';

  /// Builds a checkout URL that carries the Supabase user id as
  /// client_reference_id so the Stripe webhook can upgrade the right
  /// account after payment, plus a prefilled email for convenience.
  static Uri checkoutUri(String baseUrl, {String? userId, String? email}) {
    final params = <String, String>{};
    if (userId != null && userId.isNotEmpty) {
      params['client_reference_id'] = userId;
    }
    if (email != null && email.isNotEmpty) {
      params['prefilled_email'] = email;
    }
    return Uri.parse(baseUrl).replace(queryParameters: params);
  }

  static Future<void> launchCheckout(Uri uri) async {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
