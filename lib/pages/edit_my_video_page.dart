// v1.3：改自己投稿的标题 / 封面。一次改一个，改之前把新旧对比给你看，按「确认修改」才提交。

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../ai_img.dart';
import '../api.dart';
import '../adapt.dart';
import '../ui.dart';

class EditMyVideoPage extends StatefulWidget {
  const EditMyVideoPage({super.key, required this.video});
  final VideoItem video;
  @override
  State<EditMyVideoPage> createState() => _EditMyVideoPageState();
}

class _EditMyVideoPageState extends State<EditMyVideoPage> {
  final _title = TextEditingController();
  String _oldTitle = '', _oldCover = '';
  Uint8List? _newCover;
  bool _loading = true, _busy = false;
  String _err = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final v = await CreatorEdit.view(widget.video.bvid);
      final a = (v['archive'] as Map?) ?? const {};
      _oldTitle = '${a['title'] ?? widget.video.title}';
      _oldCover = '${a['cover'] ?? widget.video.cover}';
      _title.text = _oldTitle;
    } catch (e) {
      _err = '读不到这个稿件（只能改你自己的投稿）：${friendly(e)}';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _pickCover() async {
    final files = await FilePicker.pickFiles(
      type: FileType.image,
      dialogTitle: '选新封面',
      darwinOptions: jpegOnIos,
    );
    if (files.isEmpty) return;
    final out = await compute(
      _coverJpeg,
      await files.first.xFile.readAsBytes(),
    );
    if (!mounted) return;
    if (out == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('这张图读不出来')));
      return;
    }
    setState(() => _newCover = out);
  }

  static Uint8List? _coverJpeg(Uint8List b) => AiImages.shrink(b, side: 1920);

  Future<void> _submit() async {
    final t = _title.text.trim();
    final titleChanged = t.isNotEmpty && t != _oldTitle;
    if (!titleChanged && _newCover == null) return;
    if (t.length > 80) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('标题最多 80 个字')));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('确认修改这个稿件？'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (titleChanged) ...[
              Text('原标题：$_oldTitle'),
              const SizedBox(height: 4),
              Text(
                '新标题：$t',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 10),
            ],
            if (_newCover != null) const Text('封面换成你选的新图'),
            const SizedBox(height: 10),
            const Text(
              '改完 B站 会重新审核，审核期间可能暂时看不到新内容。',
              style: TextStyle(fontSize: 12.5),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认修改'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final msg = ScaffoldMessenger.of(context);
    try {
      String? cover;
      if (_newCover != null) cover = await CreatorEdit.uploadCover(_newCover!);
      await CreatorEdit.edit(
        widget.video.bvid,
        title: titleChanged ? t : null,
        cover: cover,
      );
      msg.showSnackBar(const SnackBar(content: Text('改好了，等 B站 审核')));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      msg.showSnackBar(SnackBar(content: Text('没改成：${friendly(e)}')));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: HueBar((z) => z.home, title: const Text('改标题 / 封面')),
      body: _loading
          ? const Center(child: MzLoading())
          : _err.isNotEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_err),
              ),
            )
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: ListView(
                  padding: padSafe(context, const EdgeInsets.all(16)),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cs.errorContainer.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        '这里用的是 B站 创作中心网页版的非公开接口，改得太频繁可能触发风控；'
                        '每次改完都会重新审核。一次只改一个稿件。',
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _title,
                      maxLength: 80,
                      decoration: const InputDecoration(
                        labelText: '标题',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text('封面'),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: AspectRatio(
                        aspectRatio: 16 / 10,
                        child: _newCover != null
                            ? Image.memory(_newCover!, fit: BoxFit.cover)
                            : Image.network(
                                _oldCover.startsWith('//')
                                    ? 'https:$_oldCover'
                                    : _oldCover,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => const Icon(
                                  Icons.image_not_supported_outlined,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          icon: const Icon(Icons.image_outlined),
                          label: const Text('换封面'),
                          onPressed: _busy ? null : _pickCover,
                        ),
                        if (_newCover != null)
                          TextButton(
                            onPressed: () => setState(() => _newCover = null),
                            child: const Text('用回原封面'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: Text(_busy ? '提交中…' : '确认修改'),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
