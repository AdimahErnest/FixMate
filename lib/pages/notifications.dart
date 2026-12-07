import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../app_state.dart';
import '../theme.dart';

class NotificationsPage extends StatelessWidget {
  const NotificationsPage({super.key});

  String localizedBody(
    AppNotification notification,
    String Function(String, {Map<String, String>? params}) t,
  ) {
    final body = notification.body;
    if (notification.type == 'paid_order' &&
        body.startsWith('A customer paid for: ')) {
      return t(
        'A customer paid for: {products}',
        params: {'products': body.substring('A customer paid for: '.length)},
      );
    }
    if (notification.type == 'order_status' && body.contains(' is now ')) {
      final separator = body.indexOf(' is now ');
      final product = body.substring(0, separator);
      final status = body
          .substring(separator + ' is now '.length)
          .replaceFirst(RegExp(r'\.$'), '');
      return t(
        '{product} is now {status}.',
        params: {'product': product, 'status': t(status)},
      );
    }
    const reviewPrefix =
        'Please update and resubmit your documents. Admin note: ';
    if (notification.type == 'business_verification_rejected' &&
        body.startsWith(reviewPrefix)) {
      return t(
        'Please update and resubmit your documents. Admin note: {note}',
        params: {'note': body.substring(reviewPrefix.length)},
      );
    }
    return t(body);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final t = state.tr;
    return Scaffold(
      appBar: AppBar(title: Text(t('Notifications'))),
      body: state.notifications.isEmpty
          ? Center(child: Text(t('No notifications yet.')))
          : RefreshIndicator(
              onRefresh: () async {
                state.startNotificationStream();
                await Future<void>.delayed(const Duration(milliseconds: 300));
              },
              child: ListView.separated(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                itemCount: state.notifications.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final notification = state.notifications[index];
                  return Card(
                    color: notification.isRead
                        ? null
                        : FixMateTheme.gold.withValues(alpha: .09),
                    child: ListTile(
                      leading: Icon(switch (notification.type) {
                        'paid_order' => Icons.shopping_bag_outlined,
                        'business_verification_approved' =>
                          Icons.verified_outlined,
                        'business_verification_rejected' => Icons.error_outline,
                        'subscription_seven_day' ||
                        'subscription_one_day' ||
                        'subscription_expired' => Icons.event_busy_outlined,
                        _ => Icons.local_shipping_outlined,
                      }, color: FixMateTheme.gold),
                      title: Text(t(notification.title)),
                      subtitle: Text(localizedBody(notification, t)),
                      trailing: notification.isRead
                          ? null
                          : const Icon(
                              Icons.circle,
                              size: 10,
                              color: FixMateTheme.gold,
                            ),
                      onTap: () async {
                        try {
                          await state.markNotificationRead(notification);
                        } catch (error) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  state.tr(
                                    'Could not update notification status. Please try again.',
                                  ),
                                ),
                              ),
                            );
                          }
                        }
                      },
                    ),
                  );
                },
              ),
            ),
    );
  }
}
