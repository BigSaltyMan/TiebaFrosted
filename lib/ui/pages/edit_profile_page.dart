import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/repo.dart';
import '../avatar_actions.dart';
import '../widgets/common.dart';
import '../widgets/remote_image.dart';
import '../widgets/segmented_capsule.dart';

/// 编辑个人资料页（头像、昵称、简介、性别）。
class EditProfilePage extends StatefulWidget {
  const EditProfilePage({super.key, required this.user});

  final TiebaUser user;

  @override
  State<EditProfilePage> createState() => _EditProfilePageState();
}

class _EditProfilePageState extends State<EditProfilePage> {
  late final TextEditingController _nick = TextEditingController(
    text: widget.user.nameShow.isNotEmpty
        ? widget.user.nameShow
        : widget.user.name,
  );
  late final TextEditingController _intro = TextEditingController(
    text: widget.user.intro,
  );
  late int _sex = widget.user.sex; // 1=男, 2=女
  late String _portrait = widget.user.portrait;
  bool _saving = false;
  bool _uploadingAvatar = false;

  @override
  void dispose() {
    _nick.dispose();
    _intro.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await context.read<TiebaRepo>().modifyProfile(
        nickName: _nick.text.trim(),
        intro: _intro.text.trim(),
        sex: _sex,
      );
      if (!mounted) return;
      showFrostedToast(context, '资料已保存');
      Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showFrostedToast(context, cleanError(e), level: BannerLevel.error);
    }
  }

  /// 换头像走独立的 `/c/c/img/portrait`，与昵称/简介的保存互不影响：
  /// 头像传完立刻生效，下面几个字段仍需点「保存」。
  Future<void> _changeAvatar() async {
    if (_uploadingAvatar) return;
    setState(() => _uploadingAvatar = true);
    final next = await changeAvatar(context);
    if (!mounted) return;
    setState(() {
      _uploadingAvatar = false;
      if (next != null && next.isNotEmpty) _portrait = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return FrostedPage(
      title: '编辑资料',
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? '保存中' : '保存'),
          ),
        ),
      ],
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          14,
          pageTopInset(context) + 10,
          14,
          MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          const FrostedSectionTitle('头像'),
          FrostedCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            onPressed: _uploadingAvatar ? null : _changeAvatar,
            child: Row(
              children: [
                Avatar(url: _portrait, size: 56),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _uploadingAvatar ? '上传中…' : '更换头像',
                        style: AppTextStyle.body
                            .of(context)
                            .copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _uploadingAvatar
                            ? '正在取景框里裁好并上传'
                            : '从相册选图，可拖动缩放取景',
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (_uploadingAvatar)
                  const ActivityIndicator(size: 18)
                else
                  GlyphIcon(
                    Glyphs.chevronForward,
                    size: 16,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
                  ),
              ],
            ),
          ),
          const FrostedSectionTitle('昵称'),
          FrostedCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: TextField(
              controller: _nick,
              decoration: const InputDecoration(hintText: '输入昵称'),
            ),
          ),
          const FrostedSectionTitle('简介'),
          FrostedCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: TextField(
              controller: _intro,
              minLines: 3,
              maxLines: 6,
              decoration: const InputDecoration(hintText: '写点个人介绍...'),
            ),
          ),
          const FrostedSectionTitle('性别'),
          FrostedCard(
            child: FrostedSegmentedControl<int>(
              value: _sex == 2 ? 2 : 1,
              onChanged: (v) => setState(() => _sex = v),
              segments: const [(1, '男'), (2, '女')],
            ),
          ),
        ],
      ),
    );
  }
}
