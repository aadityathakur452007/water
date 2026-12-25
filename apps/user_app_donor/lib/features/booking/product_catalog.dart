// Product catalog — presentation facts only; prices come from GET /catalog.
//
// Single 20L Water Container SKU. No price is written in this file:
// [catalogFor] stamps the latest server snapshot onto the product card.

import 'package:flutter/foundation.dart';

import 'booking_controller.dart';

/// Catalog SKU ids match the backend wire contract ('container').
enum SkuId { container }

/// One sellable product: everything the buy-box needs in one place.
@immutable
class CatalogSku {
  const CatalogSku({
    required this.id,
    required this.name,
    required this.pricePaise,
    required this.depositPaise,
    required this.capPaise,
    required this.asset,
    required this.tagline,
    required this.description,
    required this.tapNote,
  });

  final SkuId id;
  final String name;
  final int pricePaise;

  /// Server deposit + cap values, carried for the honest fact rows.
  final int depositPaise;
  final int capPaise;
  final String asset;
  final String tagline;
  final String description;
  final String tapNote;

  String get wireId => 'container';
}

/// Builds the storefront catalog card from the latest server snapshot.
List<CatalogSku> catalogFor(CatalogRates rates) => [
  CatalogSku(
    id: SkuId.container,
    name: '20L Water Container',
    pricePaise: rates.containerPaise,
    depositPaise: rates.depositPaise,
    capPaise: rates.capPaise,
    asset: 'assets/20l.jpg',
    tagline: 'Pure RO+UV water • Food-grade 20L container',
    description:
        '20 litres of lab-tested RO+UV drinking water in a sanitized food-grade '
        '20L container. Return your empty jar with its cap on your next delivery.',
    tapNote:
        'Food-grade 20L jar ready for immediate household or dispenser use.',
  ),
];

/// Lookup by id from the current server-priced list.
CatalogSku skuById(SkuId id, CatalogRates rates) =>
    catalogFor(rates).firstWhere((s) => s.id == id);
