import '../../models/models.dart';
import '../../services/auth_service.dart';

/// Maps a notification type (and its `refId`) to the screen that should open
/// when the user taps it, in the notification list or on a push notification.
class NotificationRoutes {
  NotificationRoutes._();

  static String? routeFor(String type, String? refId) {
    switch (type) {
      case 'new_message':
        return '/conversations';

      case 'new_listing':
        return (refId != null && refId.isNotEmpty)
            ? '/listing/$refId'
            : '/notifications';

      case 'listing_certified':
        return (refId != null && refId.isNotEmpty)
            ? '/listing/$refId'
            : '/notifications';

      case 'visit_received':
      case 'visit_confirmed':
      case 'visit_cancelled':
        return _isOwner() ? '/hote-visits' : '/bookings';

      case 'booking_received':
      case 'booking_confirmed':
      case 'booking_cancelled':
      case 'payment_received':
      case 'review_received':
      case 'rental_request':
      case 'rental_responded':
        return '/bookings';

      default:
        return null;
    }
  }

  static bool _isOwner() {
    final role = AuthService().currentUser?.role;
    return role == UserRole.hote || role == UserRole.agent;
  }
}
