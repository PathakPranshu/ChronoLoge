import 'package:flutter/material.dart';

import '../services/neighbourhood.dart';
import '../themes/app_tokens.dart';

/// The place's name and Google's one-line description on a stop's card.
class NeighbourhoodHeader extends StatelessWidget {
  const NeighbourhoodHeader({
    required this.place,
    this.isNearby = false,
    super.key,
  });

  final Neighbourhood place;
  final bool isNearby;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          isNearby ? 'Near ${place.name}' : place.name,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (place.description.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            place.description,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.sm),
      ],
    );
  }
}
