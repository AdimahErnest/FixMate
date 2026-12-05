import 'package:flutter/foundation.dart';

class CartItem {
  CartItem({
    this.productId,
    required this.name,
    required this.price,
    required this.supplierName,
    this.quantity = 1,
  });

  final String? productId;
  final String name;
  final double price;
  final String supplierName;
  int quantity;

  String get key => productId ?? name;

  CartItem copyWith({int? quantity}) => CartItem(
        productId: productId,
        name: name,
        price: price,
        supplierName: supplierName,
        quantity: quantity ?? this.quantity,
      );
}

class CartController extends ChangeNotifier {
  final List<CartItem> _items = [];

  List<CartItem> get items => _items;

  int get count => _items.fold(0, (sum, item) => sum + item.quantity);

  double get total =>
      _items.fold(0, (sum, item) => sum + item.price * item.quantity);

  void add({
    String? productId,
    required String name,
    required double price,
    required String supplierName,
  }) {
    final key = productId ?? name;
    final index = _items.indexWhere((item) => item.key == key);
    if (index >= 0) {
      _items[index] = _items[index].copyWith(
        quantity: _items[index].quantity + 1,
      );
    } else {
      _items.add(CartItem(
        productId: productId,
        name: name,
        price: price,
        supplierName: supplierName,
      ));
    }
    notifyListeners();
  }

  void remove(String key) {
    _items.removeWhere((item) => item.key == key);
    notifyListeners();
  }

  void increase(String key) {
    final index = _items.indexWhere((item) => item.key == key);
    if (index < 0) return;
    _items[index] = _items[index].copyWith(
      quantity: _items[index].quantity + 1,
    );
    notifyListeners();
  }

  void decrease(String key) {
    final index = _items.indexWhere((item) => item.key == key);
    if (index < 0) return;
    if (_items[index].quantity > 1) {
      _items[index] = _items[index].copyWith(
        quantity: _items[index].quantity - 1,
      );
    } else {
      _items.removeAt(index);
    }
    notifyListeners();
  }

  void restore(CartItem item, int index) {
    if (_items.any((existing) => existing.key == item.key)) return;
    final position = index > _items.length ? _items.length : index;
    _items.insert(position, item);
    notifyListeners();
  }

  void clear() {
    if (_items.isEmpty) return;
    _items.clear();
    notifyListeners();
  }
}
