import 'package:xml/xml.dart';

import '../models/content.dart';

/// XMLTV (EPG) parser. Extracts programmes per channel id.
///
/// Handles the datetime formats found in the wild:
///   20231201183000 +0100, 20231201183000, 2023-12-01 18:30:00
class XmltvParser {
  static List<EpgProgram> parse(String content) {
    final programs = <EpgProgram>[];
    XmlDocument doc;
    try {
      doc = XmlDocument.parse(content);
    } catch (_) {
      return programs; // corrupt EPG should never crash playback
    }
    for (final p in doc.findAllElements('programme')) {
      final channel = p.getAttribute('channel');
      final start = _parseTime(p.getAttribute('start'));
      final stop = _parseTime(p.getAttribute('stop'));
      if (channel == null || start == null || stop == null) continue;
      final title = p.findElements('title').firstOrNull?.innerText ?? '';
      if (title.isEmpty) continue;
      programs.add(EpgProgram(
        channelKey: channel,
        start: start,
        stop: stop,
        title: title,
        description: p.findElements('desc').firstOrNull?.innerText,
      ));
    }
    return programs;
  }

  /// Maps channel ids to display names from <channel> elements.
  static Map<String, String> parseChannelNames(String content) {
    try {
      final doc = XmlDocument.parse(content);
      return {
        for (final c in doc.findAllElements('channel'))
          if (c.getAttribute('id') != null)
            c.getAttribute('id')!:
                c.findElements('display-name').firstOrNull?.innerText ?? '',
      };
    } catch (_) {
      return {};
    }
  }

  static DateTime? _parseTime(String? raw) {
    if (raw == null) return null;
    final s = raw.trim();
    // XMLTV format: yyyyMMddHHmmss [+zzzz]
    final m = RegExp(r'^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})\s*([+-]\d{4})?')
        .firstMatch(s);
    if (m != null) {
      final year = int.parse(m.group(1)!);
      final month = int.parse(m.group(2)!);
      final day = int.parse(m.group(3)!);
      final hour = int.parse(m.group(4)!);
      final minute = int.parse(m.group(5)!);
      final second = int.parse(m.group(6)!);
      final tz = m.group(7);
      if (tz != null) {
        final sign = tz.startsWith('-') ? -1 : 1;
        final tzH = int.parse(tz.substring(1, 3));
        final tzM = int.parse(tz.substring(3, 5));
        final offset = Duration(hours: tzH, minutes: tzM) * sign;
        return DateTime.utc(year, month, day, hour, minute, second)
            .subtract(offset)
            .toLocal();
      }
      return DateTime(year, month, day, hour, minute, second);
    }
    return DateTime.tryParse(s);
  }
}
