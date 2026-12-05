import 'package:fixmate/controllers/cart_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cart controller adds, updates, and removes items', () {
    final cart = CartController();

    cart.add(
      productId: 'product-1',
      name: 'Drill',
      price: 15000,
      supplierName: 'Fix Supplies',
    );
    cart.add(
      productId: 'product-1',
      name: 'Drill',
      price: 15000,
      supplierName: 'Fix Supplies',
    );

    expect(cart.count, 2);
    expect(cart.total, 30000);

    cart.decrease('product-1');
    expect(cart.count, 1);

    cart.remove('product-1');
    expect(cart.count, 0);
    expect(cart.items, isEmpty);
  });

  test('cart controller prevents duplicate restored items', () {
    final cart = CartController();
    final item = CartItem(
      productId: 'product-1',
      name: 'Hammer',
      price: 5000,
      supplierName: 'Fix Supplies',
    );

    cart.restore(item, 0);
    cart.restore(item, 0);

    expect(cart.items, hasLength(1));
  });
}
