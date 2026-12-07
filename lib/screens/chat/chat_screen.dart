import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_gate.dart';
import '../../repositories/message_repository.dart';
import '../../services/auth_service.dart';
import '../../services/message_center.dart';
import '../../shared/widgets/auth_required_view.dart';
import '../../theme/flex_theme.dart';

/// Full conversation with one user, WhatsApp-style.
///
/// - renders the complete server history (not only newly sent messages);
/// - groups messages by day;
/// - sends optimistically and lets the user retry a failed message;
/// - polls for new messages while the screen is open and marks them read.
class ChatScreen extends StatefulWidget {
  final String recipientId;
  final String recipientName;
  final String? recipientPhotoUrl;
  final String? listingId;
  final String? listingTitle;
  final String initialMessage;

  const ChatScreen({
    super.key,
    required this.recipientId,
    this.recipientName = '',
    this.recipientPhotoUrl,
    this.listingId,
    this.listingTitle,
    this.initialMessage = '',
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

enum _MessageStatus { sending, sent, failed }

class _ChatMessage {
  final String id;
  final String text;
  final bool isMe;
  final DateTime time;
  final bool isRead;
  _MessageStatus status;

  _ChatMessage({
    required this.id,
    required this.text,
    required this.isMe,
    required this.time,
    this.isRead = false,
    this.status = _MessageStatus.sent,
  });

  factory _ChatMessage.fromMap(Map<String, dynamic> map, String myId) {
    final senderId = (map['senderId'] ?? '').toString();
    return _ChatMessage(
      id: (map['id'] ?? '').toString(),
      text: (map['content'] ?? '').toString(),
      isMe: myId.isNotEmpty ? senderId == myId : false,
      time: DateTime.tryParse((map['createdAt'] ?? '').toString())?.toLocal() ??
          DateTime.now(),
      isRead: map['isRead'] == true,
    );
  }
}

class _ChatScreenState extends State<ChatScreen> {
  final _messageController = TextEditingController();
  final _scrollController = ScrollController();
  final _inputFocus = FocusNode();
  final _repo = MessageRepository();

  final List<_ChatMessage> _messages = [];
  bool _isLoading = true;
  bool _isSending = false;
  String? _error;
  Timer? _poll;
  int _tempCounter = 0;

  String get _myId => AuthService().currentUser?.id ?? '';

  @override
  void initState() {
    super.initState();
    if (widget.initialMessage.trim().isNotEmpty) {
      _messageController.text = widget.initialMessage.trim();
    }
    if (!AuthGate.isGuest) {
      _loadHistory();
      _poll = Timer.periodic(
        const Duration(seconds: 5),
        (_) => _loadHistory(silent: true),
      );
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _messageController.dispose();
    _scrollController.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  Future<void> _loadHistory({bool silent = false}) async {
    if (AuthGate.isGuest) return;
    if (!silent && mounted) setState(() => _isLoading = true);
    try {
      final history = await _repo.getConversation(
        widget.recipientId,
        listingId: widget.listingId,
      );
      if (!mounted) return;

      final server = history
          .map((m) => _ChatMessage.fromMap(m, _myId))
          .toList()
        ..sort((a, b) => a.time.compareTo(b.time));

      // Keep local messages that are still being sent or failed.
      final pending = _messages
          .where((m) => m.status != _MessageStatus.sent)
          .toList();

      final serverIds = server.map((m) => m.id).toSet();
      pending.removeWhere((m) => serverIds.contains(m.id));

      setState(() {
        _messages
          ..clear()
          ..addAll(server)
          ..addAll(pending);
        _messages.sort((a, b) => a.time.compareTo(b.time));
        _isLoading = false;
        _error = null;
      });

      MessageCenter.instance.refresh();
      if (!silent) _scrollToBottom(jump: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        if (!silent) _error = 'Impossible de charger la conversation.';
      });
    }
  }

  Future<void> _sendMessage() async {
    if (AuthGate.isGuest) return;
    final text = _messageController.text.trim();
    if (text.isEmpty || _isSending) return;

    final temp = _ChatMessage(
      id: 'local-${DateTime.now().microsecondsSinceEpoch}-${_tempCounter++}',
      text: text,
      isMe: true,
      time: DateTime.now(),
      status: _MessageStatus.sending,
    );

    setState(() {
      _isSending = true;
      _messages.add(temp);
      _messageController.clear();
    });
    _scrollToBottom();

    try {
      final created = await _repo.sendMessage(
        recipientId: widget.recipientId,
        content: text,
        listingId: widget.listingId,
      );
      if (!mounted) return;
      setState(() {
        temp.status = _MessageStatus.sent;
        if (created != null) {
          final realId = (created['id'] ?? '').toString();
          if (realId.isNotEmpty) {
            final index = _messages.indexOf(temp);
            if (index >= 0) {
              _messages[index] = _ChatMessage(
                id: realId,
                text: text,
                isMe: true,
                time: DateTime.tryParse(
                          (created['createdAt'] ?? '').toString(),
                        )?.toLocal() ??
                        temp.time,
                isRead: created['isRead'] == true,
              );
            }
          }
        }
      });
    } catch (e) {
      debugPrint('Send error: $e');
      if (!mounted) return;
      setState(() => temp.status = _MessageStatus.failed);
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  Future<void> _retry(_ChatMessage message) async {
    if (message.status == _MessageStatus.sending) return;
    setState(() => message.status = _MessageStatus.sending);
    try {
      final created = await _repo.sendMessage(
        recipientId: widget.recipientId,
        content: message.text,
        listingId: widget.listingId,
      );
      if (!mounted) return;
      setState(() {
        message.status = _MessageStatus.sent;
        if (created != null && (created['id'] ?? '').toString().isNotEmpty) {
          final index = _messages.indexOf(message);
          if (index >= 0) {
            _messages[index] = _ChatMessage(
              id: created['id'].toString(),
              text: message.text,
              isMe: true,
              time: DateTime.tryParse(
                        (created['createdAt'] ?? '').toString(),
                      )?.toLocal() ??
                      message.time,
            );
          }
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => message.status = _MessageStatus.failed);
    }
  }

  void _scrollToBottom({bool jump = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      final target = _scrollController.position.maxScrollExtent;
      if (jump) {
        _scrollController.jumpTo(target);
      } else {
        _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (AuthGate.isGuest) {
      return Scaffold(
        backgroundColor: isDark ? FlexColors.neutral900 : FlexColors.neutral50,
        appBar: AppBar(
          leading: const BackButton(),
          title: const Text('Messagerie', style: FlexTextStyles.h3),
          backgroundColor: Colors.transparent,
          elevation: 0,
        ),
        body: AuthRequiredView(
          icon: Icons.chat_bubble_outline_rounded,
          title: 'Connexion requise',
          message:
              'Connectez-vous pour contacter cet hôte et démarrer la conversation.',
          actionLabel: 'Se connecter',
          onAction: () => context.push('/auth'),
        ),
      );
    }

    return Scaffold(
      backgroundColor: isDark ? FlexColors.neutral900 : FlexColors.neutral50,
      appBar: _buildAppBar(isDark),
      body: Column(
        children: [
          if ((widget.listingId ?? '').isNotEmpty)
            _ListingContextBar(
              listingId: widget.listingId!,
              title: widget.listingTitle ?? '',
              isDark: isDark,
            ),
          Expanded(child: _buildBody(isDark)),
          _buildInputBar(isDark),
        ],
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(bool isDark) {
    return AppBar(
      leading: const BackButton(),
      backgroundColor: isDark ? FlexColors.neutral900 : Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      titleSpacing: 0,
      title: Row(
        children: [
          _HeaderAvatar(
            name: widget.recipientName,
            photoUrl: widget.recipientPhotoUrl,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  widget.recipientName.isEmpty
                      ? 'Discussion'
                      : widget.recipientName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: FlexTextStyles.label.copyWith(
                    fontWeight: FontWeight.w700,
                    color: isDark ? FlexColors.neutral0 : FlexColors.neutral900,
                  ),
                ),
                Text(
                  (widget.listingTitle ?? '').isNotEmpty
                      ? widget.listingTitle!
                      : 'Répond généralement rapidement',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: FlexTextStyles.caption.copyWith(
                    fontSize: 11,
                    color: FlexColors.neutral400,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        IconButton(
          tooltip: 'Actualiser',
          icon: const Icon(Icons.refresh_rounded, size: 20),
          onPressed: () => _loadHistory(),
        ),
      ],
    );
  }

  Widget _buildBody(bool isDark) {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: FlexColors.primary500),
      );
    }
    if (_messages.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadHistory,
        color: FlexColors.primary500,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(height: MediaQuery.of(context).size.height * 0.18),
            Center(
              child: Padding(
                padding: const EdgeInsets.all(FlexSpacing.lg),
                child: Column(
                  children: [
                    Container(
                      width: 76,
                      height: 76,
                      decoration: BoxDecoration(
                        color: FlexColors.primary500.withValues(alpha: 0.1),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.waving_hand_rounded,
                        size: 32,
                        color: FlexColors.primary500,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Démarrez la conversation',
                      style: FlexTextStyles.h3
                          .copyWith(color: FlexColors.neutral500),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Envoyez un premier message à ${widget.recipientName.isEmpty ? 'cet hôte' : widget.recipientName}.',
                      textAlign: TextAlign.center,
                      style: FlexTextStyles.caption
                          .copyWith(color: FlexColors.neutral500),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_rounded,
                size: 48, color: FlexColors.neutral400),
            const SizedBox(height: 10),
            Text(_error!, style: FlexTextStyles.caption),
            TextButton(onPressed: _loadHistory, child: const Text('Réessayer')),
          ],
        ),
      );
    }

    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      itemCount: _messages.length,
      itemBuilder: (context, index) {
        final message = _messages[index];
        final previous = index > 0 ? _messages[index - 1] : null;
        final showDate = previous == null ||
            !_sameDay(previous.time, message.time);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showDate) _DateSeparator(date: message.time),
            _MessageBubble(
              message: message,
              isDark: isDark,
              showAvatar: !message.isMe &&
                  (index == _messages.length - 1 ||
                      _messages[index + 1].isMe ||
                      _messages[index + 1].time
                              .difference(message.time)
                              .inMinutes >
                          3),
              onRetry: () => _retry(message),
            ),
          ],
        );
      },
    );
  }

  Widget _buildInputBar(bool isDark) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: isDark ? FlexColors.neutral900 : Colors.white,
        border: Border(
          top: BorderSide(
            color: isDark ? FlexColors.neutral800 : FlexColors.neutral200,
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: isDark ? FlexColors.neutral800 : FlexColors.neutral100,
                  borderRadius: BorderRadius.circular(FlexRadius.xl),
                ),
                child: TextField(
                  controller: _messageController,
                  focusNode: _inputFocus,
                  minLines: 1,
                  maxLines: 5,
                  textCapitalization: TextCapitalization.sentences,
                  keyboardType: TextInputType.multiline,
                  onSubmitted: (_) => _sendMessage(),
                  decoration: const InputDecoration(
                    hintText: 'Écrivez un message…',
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(vertical: 11),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: _isSending
                    ? FlexColors.primary500.withValues(alpha: 0.6)
                    : FlexColors.primary500,
                shape: BoxShape.circle,
              ),
              child: Material(
                color: Colors.transparent,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: _isSending ? null : _sendMessage,
                  child: const Icon(
                    Icons.send_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}

class _ListingContextBar extends StatelessWidget {
  final String listingId;
  final String title;
  final bool isDark;

  const _ListingContextBar({
    required this.listingId,
    required this.title,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      color: isDark
          ? FlexColors.neutral800
          : FlexColors.primary500.withValues(alpha: 0.06),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: FlexColors.primary500.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(
              Icons.home_work_rounded,
              size: 18,
              color: FlexColors.primary500,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title.isEmpty ? 'Annonce liée à cette discussion' : title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: FlexTextStyles.caption.copyWith(
                fontWeight: FontWeight.w600,
                color: isDark ? FlexColors.neutral100 : FlexColors.neutral800,
              ),
            ),
          ),
          TextButton(
            onPressed: () => context.push('/listing/$listingId'),
            child: const Text(
              "Voir l'annonce",
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _HeaderAvatar extends StatelessWidget {
  final String name;
  final String? photoUrl;

  const _HeaderAvatar({required this.name, this.photoUrl});

  @override
  Widget build(BuildContext context) {
    final photo = photoUrl;
    if (photo != null && photo.isNotEmpty) {
      return ClipOval(
        child: CachedNetworkImage(
          imageUrl: photo,
          width: 38,
          height: 38,
          fit: BoxFit.cover,
          errorWidget: (_, __, ___) => _initials(),
        ),
      );
    }
    return _initials();
  }

  Widget _initials() {
    final trimmed = name.trim();
    final initial = trimmed.isEmpty ? '?' : trimmed[0].toUpperCase();
    return Container(
      width: 38,
      height: 38,
      decoration: const BoxDecoration(
        color: FlexColors.primary500,
        shape: BoxShape.circle,
      ),
      child: Center(
        child: Text(
          initial,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: 16,
          ),
        ),
      ),
    );
  }
}

class _DateSeparator extends StatelessWidget {
  final DateTime date;

  const _DateSeparator({required this.date});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(date.year, date.month, date.day);
    final diff = today.difference(day).inDays;

    String label;
    if (diff == 0) {
      label = "Aujourd'hui";
    } else if (diff == 1) {
      label = 'Hier';
    } else {
      const months = [
        'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
        'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
      ];
      label = '${date.day} ${months[date.month - 1]} ${date.year}';
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: isDark ? FlexColors.neutral800 : Colors.white,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: isDark ? FlexColors.neutral700 : FlexColors.neutral200,
            ),
          ),
          child: Text(
            label,
            style: FlexTextStyles.caption.copyWith(
              fontSize: 11,
              color: FlexColors.neutral500,
            ),
          ),
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  final _ChatMessage message;
  final bool isDark;
  final bool showAvatar;
  final VoidCallback onRetry;

  const _MessageBubble({
    required this.message,
    required this.isDark,
    required this.showAvatar,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final isMe = message.isMe;
    final failed = message.status == _MessageStatus.failed;
    final sending = message.status == _MessageStatus.sending;

    return Padding(
      padding: EdgeInsets.only(
        bottom: 3,
        top: showAvatar ? 6 : 0,
        left: isMe ? 48 : 0,
        right: isMe ? 0 : 28,
      ),
      child: Row(
        mainAxisAlignment:
            isMe ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isMe) ...[
            SizedBox(
              width: 28,
              child: showAvatar ? const _SmallAvatar() : const SizedBox(),
            ),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: GestureDetector(
              onTap: failed ? onRetry : null,
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 10, 6),
                decoration: BoxDecoration(
                  color: isMe
                      ? (failed
                          ? FlexColors.error
                          : FlexColors.primary500)
                      : (isDark ? FlexColors.neutral800 : Colors.white),
                  borderRadius: BorderRadius.only(
                    topLeft: const Radius.circular(16),
                    topRight: const Radius.circular(16),
                    bottomLeft: Radius.circular(isMe ? 16 : 4),
                    bottomRight: Radius.circular(isMe ? 4 : 16),
                  ),
                  border: isMe
                      ? null
                      : Border.all(
                          color: isDark
                              ? FlexColors.neutral700
                              : FlexColors.neutral200,
                        ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      message.text,
                      style: TextStyle(
                        color: isMe
                            ? Colors.white
                            : (isDark ? FlexColors.neutral0 : FlexColors.neutral800),
                        fontSize: 14.5,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (failed) ...[
                          const Icon(Icons.error_outline_rounded,
                              size: 13, color: Colors.white),
                          const SizedBox(width: 3),
                          const Text(
                            'Réessayer',
                            style: TextStyle(
                              fontSize: 10,
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 6),
                        ] else if (sending) ...[
                          Icon(
                            Icons.schedule_rounded,
                            size: 12,
                            color: isMe ? Colors.white70 : FlexColors.neutral400,
                          ),
                          const SizedBox(width: 4),
                        ],
                        Text(
                          _formatTime(message.time),
                          style: TextStyle(
                            fontSize: 10,
                            color: isMe
                                ? Colors.white70
                                : FlexColors.neutral400,
                          ),
                        ),
                        if (isMe) ...[
                          const SizedBox(width: 3),
                          Icon(
                            message.isRead
                                ? Icons.done_all_rounded
                                : Icons.done_rounded,
                            size: 14,
                            color: message.isRead
                                ? const Color(0xFF8BC7FF)
                                : Colors.white70,
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _formatTime(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

class _SmallAvatar extends StatelessWidget {
  const _SmallAvatar();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 26,
      height: 26,
      decoration: BoxDecoration(
        color: FlexColors.primary500.withValues(alpha: 0.15),
        shape: BoxShape.circle,
      ),
      child: const Icon(
        Icons.person_rounded,
        size: 15,
        color: FlexColors.primary500,
      ),
    );
  }
}
