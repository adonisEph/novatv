import 'package:xml/xml.dart';
import 'package:xml/xml_events.dart';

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


  /// Version streaming et paresseuse du parseur — indispensable pour les
  /// XMLTV de fournisseurs qui font des dizaines de Mo : pas d'arbre DOM
  /// en mémoire, les programmes sont émis au fil de la lecture et peuvent
  /// être insérés en batch au fur et à mesure.
  static Iterable<EpgProgram> parseStream(String content) sync* {
    String? channel;
    DateTime? start;
    DateTime? stop;
    final titleBuf = StringBuffer();
    final descBuf = StringBuffer();
    var inProgramme = false;
    var inTitle = false;
    var inDesc = false;

    try {
      for (final event in parseEvents(content)) {
        if (event is XmlStartElementEvent) {
          if (event.name == 'programme') {
            inProgramme = true;
            channel = null;
            start = null;
            stop = null;
            titleBuf.clear();
            descBuf.clear();
            for (final attr in event.attributes) {
              if (attr.name == 'channel') channel = attr.value;
              if (attr.name == 'start') start = _parseTime(attr.value);
              if (attr.name == 'stop') stop = _parseTime(attr.value);
            }
          } else if (inProgramme && event.name == 'title') {
            inTitle = true;
          } else if (inProgramme && event.name == 'desc') {
            inDesc = true;
          }
        } else if (event is XmlTextEvent) {
          if (inTitle) titleBuf.write(event.value);
          if (inDesc) descBuf.write(event.value);
        } else if (event is XmlCDATAEvent) {
          if (inTitle) titleBuf.write(event.value);
          if (inDesc) descBuf.write(event.value);
        } else if (event is XmlEndElementEvent) {
          if (event.name == 'title') {
            inTitle = false;
          } else if (event.name == 'desc') {
            inDesc = false;
          } else if (event.name == 'programme') {
            inProgramme = false;
            final title = titleBuf.toString().trim();
            if (channel != null &&
                start != null &&
                stop != null &&
                title.isNotEmpty) {
              final desc = descBuf.toString().trim();
              yield EpgProgram(
                channelKey: channel!,
                start: start!,
                stop: stop!,
                title: title,
                description: desc.isEmpty ? null : desc,
              );
            }
          }
        }
      }
    } catch (_) {
      // XML corrompu : on garde ce qui a été lu — jamais de crash.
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
