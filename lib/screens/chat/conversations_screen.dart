import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_gate.dart';
import '../../repositories/message_repository.dart';
import '../../services/message_center.dart';
import '../../shared/widgets/auth_required_view.dart';
import '../../theme/flex_theme.dart';

/// WhatsApp-style conversation list.
///
/// The server computes one summary per peer (latest message, unread count,
/// listing context) so the screen only has to render the rows.
class ConversationsScreen extends StatefulWidget {
  const ConversationsScreen({super.key});

  @override
  State<ConversationsScreen> createState() => _ConversationsScreenState();
}

class _ConversationsScreenState extends State<ConversationsScreen> {
  final _repo = MessageRepository();
  final _searchController = TextEditingController();

  List<ConversationSummary> _conversations = [];
  bool _isLoading = true;
  String? _error;
  String _search = '';
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    if (AuthGate.isGuest) {
      _isLoading = false;
    } else {
      _load();
      _poll = Timer.periodic(const Duration(seconds: 12), (_) => _load(silent: true));
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (AuthGate.isGuest) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }
    if (!silent && mounted) setState(() => _isLoading = true);
    try {
      final list = await _repo.getConversations();
      if (!mounted) return;
      setState(() {
        _conversations = list;
        _isLoading = false;
        _error = null;
      });
      MessageCenter.instance.refresh();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = 'Impossible de charger vos discussions.';
      });
    }
  }

  List<ConversationSummary> get _filtered {
    if (_search.trim().isEmpty) return _conversations;
    final query = _search.toLowerCase();
    return _conversations.where((c) {
      return c.otherUserName.toLowerCase().contains(query) ||
          c.listingTitle.toLowerCase().contains(query) ||
          c.lastMessage.toLowerCase().contains(query);
    }).toList();
  }

  void _openChat(ConversationSummary c) {
    final params = <String, String>{
      if (c.otherUserName.isNotEmpty) 'name': c.otherUserName,
      if (c.otherUserPhotoUrl != null && c.otherUserPhotoUrl!.isNotEmpty)
        'photo': c.otherUserPhotoUrl!,
      if (c.listingId != null && c.listingId!.isNotEmpty)
        'listingId': c.listingId!,
      if (c.listingTitle.isNotEmpty) 'listingTitle': c.listingTitle,
    };
    final query = params.isEmpty
        ? ''
        : '?${params.entries.map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}').join('&')}';
    context.push('/chat/${c.otherUserId}$query').then((_) => _load(silent: true));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? FlexColors.neutral900 : FlexColors.neutral50,
      appBar: AppBar(
        title: const Text('Messagerie', style: FlexTextStyles.h3),
        automaticallyImplyLeading: false,
        elevation: 0,
        backgroundColor: Colors.transparent,
        actions: [
          if (!AuthGate.isGuest)
            IconButton(
              tooltip: 'Actualiser',
              icon: const Icon(Icons.refresh_rounded, size: 20),
              onPressed: _load,
            ),
        ],
      ),
      body: AuthGate.isGuest
          ? AuthRequiredView(
              icon: Icons.chat_bubble_outline_rounded,
              title: 'Connexion requise',
              message:
                  'Connectez-vous pour retrouver vos conversations avec les hôtes.',
              actionLabel: 'Se connecter',
              onAction: () => context.push('/auth'),
            )
          : _isLoading
              ? const Center(
                  child: CircularProgressIndicator(color: FlexColors.primary500),
                )
              : RefreshIndicator(
                  onRefresh: () => _load(silent: true),
                  color: FlexColors.primary500,
                  child: CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(child: _buildSearch(isDark)),
                      if (_error != null)
                        SliverToBoxAdapter(child: _buildError(isDark)),
                      if (_filtered.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: _buildEmpty(),
                        )
                      else
                        SliverList.separated(
                          itemCount: _filtered.length,
                          separatorBuilder: (_, __) => Divider(
                            height: 1,
                            thickness: 1,
                            color: isDark
                                ? FlexColors.neutral800
                                : FlexColors.neutral200,
                            indent: 76,
                          ),
                          itemBuilder: (_, i) => _ConversationTile(
                            conversation: _filtered[i],
                            isDark: isDark,
                            onTap: () => _openChat(_filtered[i]),
                          ),
                        ),
                      const SliverToBoxAdapter(
                        child: SizedBox(height: FlexSpacing.lg),
                      ),
                    ],
                  ),
                ),
    );
  }

  Widget _buildSearch(bool isDark) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        FlexSpacing.md,
        4,
        FlexSpacing.md,
        FlexSpacing.sm,
      ),
      child: TextField(
        controller: _searchController,
        onChanged: (value) => setState(() => _search = value),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: 'Rechercher une discussion',
          prefixIcon: const Icon(Icons.search_rounded, size: 20),
          suffixIcon: _search.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _search = '');
                  },
                ),
          filled: true,
          fillColor: isDark ? FlexColors.neutral800 : Colors.white,
          contentPadding: const EdgeInsets.symmetric(vertical: 4),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(FlexRadius.full),
            borderSide: BorderSide(
              color: isDark ? FlexColors.neutral700 : FlexColors.neutral200,
            ),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(FlexRadius.full),
            borderSide: BorderSide(
              color: isDark ? FlexColors.neutral700 : FlexColors.neutral200,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildError(bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: FlexSpacing.md),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: FlexColors.error.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(FlexRadius.md),
          border: Border.all(color: FlexColors.error.withValues(alpha: 0.3)),
        ),
        child: Row(
          children: [
            const Icon(Icons.error_outline_rounded,
                color: FlexColors.error, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _error!,
                style: FlexTextStyles.caption.copyWith(color: FlexColors.error),
              ),
            ),
            TextButton(onPressed: _load, child: const Text('Réessayer')),
          ],
        ),
      ),
    );
  }

  Widget _buildEmpty() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(FlexSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                color: FlexColors.primary500.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.chat_bubble_outline_rounded,
                size: 38,
                color: FlexColors.primary500,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              _search.isEmpty ? 'Aucune discussion' : 'Aucun résultat',
              style: FlexTextStyles.h3.copyWith(color: FlexColors.neutral500),
            ),
            const SizedBox(height: 8),
            Text(
              _search.isEmpty
                  ? 'Contactez un hôte depuis la fiche\nd\'un logement pour démarrer une conversation.'
                  : 'Essayez un autre nom ou un autre mot-clé.',
              textAlign: TextAlign.center,
              style: FlexTextStyles.caption.copyWith(color: FlexColors.neutral500),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConversationTile extends StatelessWidget {
  final ConversationSummary conversation;
  final bool isDark;
  final VoidCallback onTap;

  const _ConversationTile({
    required this.conversation,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final hasUnread = conversation.unreadCount > 0;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: FlexSpacing.md,
            vertical: 12,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _Avatar(conversation: conversation),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            conversation.otherUserName.isEmpty
                                ? 'Utilisateur Flex'
                                : conversation.otherUserName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: FlexTextStyles.label.copyWith(
                              fontWeight:
                                  hasUnread ? FontWeight.w700 : FontWeight.w600,
                              color: isDark
                                  ? FlexColors.neutral0
                                  : FlexColors.neutral900,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _formatTime(conversation.lastMessageAt),
                          style: FlexTextStyles.caption.copyWith(
                            fontSize: 11,
                            color: hasUnread
                                ? FlexColors.primary500
                                : FlexColors.neutral400,
                            fontWeight:
                                hasUnread ? FontWeight.w600 : FontWeight.normal,
                          ),
                        ),
                      ],
                    ),
                    if (conversation.listingTitle.isNotEmpty ||
                        conversation.unreadCount >= 0) ...[
                      const SizedBox(height: 2),
                    ],
                    if (conversation.listingTitle.isNotEmpty)
                      Row(
                        children: [
                          const Icon(
                            Icons.home_work_outlined,
                            size: 11,
                            color: FlexColors.neutral400,
                          ),
                          const SizedBox(width: 3),
                          Expanded(
                            child: Text(
                              conversation.listingTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: FlexTextStyles.caption.copyWith(
                                fontSize: 11,
                                color: FlexColors.neutral400,
                              ),
                            ),
                          ),
                        ],
                      ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        if (conversation.lastMessageIsMine)
                          const Padding(
                            padding: EdgeInsets.only(right: 4),
                            child: Icon(
                              Icons.done_all_rounded,
                              size: 14,
                              color: FlexColors.primary500,
                            ),
                          ),
                        Expanded(
                          child: Text(
                            conversation.lastMessage,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: FlexTextStyles.caption.copyWith(
                              color: hasUnread
                                  ? (isDark
                                      ? FlexColors.neutral200
                                      : FlexColors.neutral700)
                                  : FlexColors.neutral500,
                              fontWeight:
                                  hasUnread ? FontWeight.w500 : FontWeight.normal,
                            ),
                          ),
                        ),
                        if (hasUnread) ...[
                          const SizedBox(width: 8),
                          Container(
                            constraints: const BoxConstraints(minWidth: 20),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: const BoxDecoration(
                              color: FlexColors.primary500,
                              borderRadius:
                                  BorderRadius.all(Radius.circular(999)),
                            ),
                            child: Text(
                              conversation.unreadCount > 99
                                  ? '99+'
                                  : '${conversation.unreadCount}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _formatTime(DateTime t) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(t.year, t.month, t.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) {
      return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    }
    if (diff == 1) return 'Hier';
    if (diff < 7) {
      const days = ['Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam', 'Dim'];
      return days[(t.weekday - 1).clamp(0, 6)];
    }
    return '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')}/${t.year}';
  }
}

class _Avatar extends StatelessWidget {
  final ConversationSummary conversation;

  const _Avatar({required this.conversation});

  @override
  Widget build(BuildContext context) {
    final photo = conversation.otherUserPhotoUrl;
    if (photo != null && photo.isNotEmpty) {
      return ClipOval(
        child: CachedNetworkImage(
          imageUrl: photo,
          width: 52,
          height: 52,
          fit: BoxFit.cover,
          errorWidget: (_, __, ___) => _initials(),
        ),
      );
    }
    return _initials();
  }

  Widget _initials() {
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            FlexColors.primary500.withValues(alpha: 0.9),
            FlexColors.primary600,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        shape: BoxShape.circle,
      ),
      child: Center(
        child: Text(
          conversation.initials,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: 17,
          ),
        ),
      ),
    );
  }
}
