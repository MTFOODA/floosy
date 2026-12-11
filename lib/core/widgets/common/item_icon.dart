import 'package:flutter/material.dart';
import '../../../domain/entities/item_icon.dart';
import '../../../domain/entities/item_model.dart';
import '../../theme/app_design_system.dart';

IconData itemIconData(String key) => switch (key) {
  'coffee' || '☕' => Icons.coffee_rounded,
  'tea' => Icons.emoji_food_beverage_rounded,
  'food' => Icons.restaurant_rounded,
  'groceries' => Icons.local_grocery_store_rounded,
  'internet' => Icons.wifi_rounded,
  'phone' => Icons.smartphone_rounded,
  'electricity' => Icons.bolt_rounded,
  'fuel' => Icons.local_gas_station_rounded,
  'transport' => Icons.directions_bus_rounded,
  'car' || '🚗' => Icons.directions_car_rounded,
  'water' => Icons.water_drop_rounded,
  'health' => Icons.medical_services_rounded,
  'home' => Icons.home_rounded,
  'clothes' => Icons.checkroom_rounded,
  'education' => Icons.menu_book_rounded,
  'fitness' => Icons.fitness_center_rounded,
  'subscription' => Icons.subscriptions_rounded,
  'gift' => Icons.volunteer_activism_rounded,
  'pets' => Icons.pets_rounded,
  _ => Icons.shopping_bag_rounded,
};

class ItemIconPlaceholder extends StatelessWidget {
  final String name;
  final String? nameAr, icon;
  final double size;
  const ItemIconPlaceholder({
    super.key,
    required this.name,
    this.nameAr,
    this.icon,
    this.size = 30,
  });
  factory ItemIconPlaceholder.item(Item item) => ItemIconPlaceholder(
    name: item.name,
    nameAr: item.nameAr,
    icon: item.icon,
  );
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.fc.elevatedSurface,
    child: Center(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: FloosyDesign.primaryPurple.withValues(alpha: .12),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Icon(
          itemIconData(itemIconForName(name, nameAr: nameAr, preferred: icon)),
          size: size,
          color: FloosyDesign.primaryPurple,
        ),
      ),
    ),
  );
}
