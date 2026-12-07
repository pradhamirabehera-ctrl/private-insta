// Story ring — gradient border when a user has unviewed stories,
// plain grey border when all stories are viewed (Agent 3).
import 'package:flutter/material.dart';

class StoryRing extends StatelessWidget {
  const StoryRing({
    super.key,
    required this.username,
    this.avatarUrl,
    this.hasUnviewed = false,
    this.onTap,
    this.radius = 32,
  });

  final String username;
  final String? avatarUrl;
  final bool hasUnviewed;
  final VoidCallback? onTap;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final avatar = CircleAvatar(
      radius: radius - 3,
      backgroundImage: avatarUrl != null && avatarUrl!.isNotEmpty
          ? NetworkImage(avatarUrl!)
          : null,
      child: avatarUrl == null || avatarUrl!.isEmpty
          ? Text(username.isNotEmpty ? username[0].toUpperCase() : '?')
          : null,
    );
    final ring = Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: hasUnviewed
            ? const LinearGradient(
                colors: [
                  Color(0xFFFEDA75),
                  Color(0xFFFA7E1E),
                  Color(0xFFD62976),
                  Color(0xFF962FBF),
                  Color(0xFF4F5BD5)
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              )
            : null,
        border: hasUnviewed
            ? null
            : Border.all(color: colorScheme.outline, width: 2),
      ),
      child: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: colorScheme.surface,
        ),
        child: avatar,
      ),
    );
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ring,
          const SizedBox(height: 4),
          SizedBox(
            width: radius * 2 + 8,
            child: Text(
              username,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
