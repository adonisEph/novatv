import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/cache/leo_cache.dart';

/// Section « Cache » des réglages — visibilité et contrôle sur le
/// stockage des logos/affiches, crucial sur les box TV à faible mémoire.
class CacheSettingsSection extends StatefulWidget {
  const CacheSettingsSection({super.key});

  @override
  State<CacheSettingsSection> createState() => _CacheSettingsSectionState();
}

class _CacheSettingsSectionState extends State<CacheSettingsSection> {
  int? _bytes;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  Future<void> _measure() async {
    try {
      final dir = await getTemporaryDirectory();
      final cacheDir = Directory('${dir.path}/leoImageCache');
      var total = 0;
      if (await cacheDir.exists()) {
        await for (final entity
            in cacheDir.list(recursive: true, followLinks: false)) {
          if (entity is File) {
            try {
              total += await entity.length();
            } catch (_) {}
          }
        }
      }
      if (mounted) setState(() => _bytes = total);
    } catch (_) {
      if (mounted) setState(() => _bytes = 0);
    }
  }

  String _format(int bytes) {
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} Ko';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} Mo';
  }

  Future<void> _clear() async {
    setState(() => _clearing = true);
    try {
      await LeoCacheManager.instance.emptyCache();
      final dir = await getTemporaryDirectory();
      final cacheDir = Directory('${dir.path}/leoImageCache');
      if (await cacheDir.exists()) {
        await cacheDir.delete(recursive: true);
      }
    } catch (_) {}
    await _measure();
    if (mounted) {
      setState(() => _clearing = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Cache vidé — les images se retéléchargeront au besoin'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Cache des images',
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        ListTile(
          leading: const Icon(Icons.image_outlined),
          title: const Text('Logos et affiches'),
          subtitle: Text(
            _bytes == null
                ? 'Mesure en cours…'
                : '${_format(_bytes!)} utilisés — conservés 30 jours, '
                    '2000 images maximum',
          ),
          trailing: _clearing
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : TextButton(
                  onPressed: (_bytes ?? 0) == 0 ? null : _clear,
                  child: const Text('Vider'),
                ),
        ),
      ],
    );
  }
}
