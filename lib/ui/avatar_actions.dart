import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../core/html_text.dart';
import '../data/repo.dart';
import 'nav.dart';
import 'pages/avatar_crop_page.dart';
import 'routes.dart';
import 'widgets/avatar_palette.dart';
import 'widgets/common.dart';
import 'widgets/remote_image.dart';

/// 查看头像：交给现有的图片查看器，可缩放、可保存到相册（与 TiebaLite 的
/// `PhotoViewData` 头像预览一致）。
void openAvatarViewer(BuildContext context, {required String portrait}) {
  final url = tiebaAvatarUrl(portrait);
  if (url.isEmpty) return;
  openImageViewer(
    context,
    images: [
      RichImageNode(
        url: url,
        originUrl: url,
        width: AvatarCropPage.outputSide,
        height: AvatarCropPage.outputSide,
      ),
    ],
  );
}

/// 打开取景框，返回裁好的方形图（取消返回 null）。
Future<File?> openAvatarCrop(BuildContext context, File source) =>
    pushPage<File>(
      context,
      AvatarCropPage(source: source),
      // 取景界面要铺满整屏，不进平板的内容列。
      capped: false,
      dragBack: false,
    );

/// 更换头像：相册选图 → 取景框自己调 → 上传 `/c/c/img/portrait` → 写回账号缓存。
///
/// 返回值：
/// - `null`：取消选图、取消取景，或上传失败（失败时已经弹过提示）；
/// - `''`：服务端收下了但没回新路径，调用方重新拉资料即可；
/// - 其它：就是新的 portrait，可以直接替换本地展示。
Future<String?> changeAvatar(BuildContext context) async {
  final repo = context.read<TiebaRepo>();
  if (!repo.isLoggedIn) {
    showFrostedToast(context, '请先登录再换头像', level: BannerLevel.error);
    return null;
  }

  XFile? picked;
  try {
    picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 2048,
      maxHeight: 2048,
      imageQuality: 95,
    );
  } on Object catch (e) {
    if (context.mounted) {
      showFrostedToast(
        context,
        '打开相册失败：${cleanError(e)}',
        level: BannerLevel.error,
      );
    }
    return null;
  }
  if (picked == null || !context.mounted) return null;

  // 取景框：与 TiebaLite 一致，先让用户自己框，再上传。
  final cropped = await openAvatarCrop(context, File(picked.path));
  if (cropped == null || !context.mounted) return null;

  showFrostedToast(context, '正在上传头像…');
  try {
    final portrait = await repo.uploadPortrait(file: cropped);
    await repo.syncAccountPortrait(portrait);
    // 头像换了，取色缓存里那份旧图的主色也作废，下一次进「我的」会重新取色。
    AvatarPaletteCache.instance.clear();
    if (context.mounted) showFrostedToast(context, '头像已更新');
    return portrait;
  } on Object catch (e) {
    if (context.mounted) {
      showFrostedToast(context, cleanError(e), level: BannerLevel.error);
    }
    return null;
  } finally {
    try {
      if (await cropped.exists()) await cropped.delete();
    } on Object {
      // 临时文件清不掉不影响结果，交给系统回收
    }
  }
}
