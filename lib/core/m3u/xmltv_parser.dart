import 'dart:convert';
import 'dart:io';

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

  /// Parses an XMLTV file directly from disk, block by block — the only
  /// memory-safe option for provider feeds of 50-300 Mo. Reads in chunks,
  /// extracts complete `<programme>…</programme>` blocks and parses each as
  /// an XML fragment (entities and CDATA handled by the xml package).
  /// Peak memory stays bounded to a few Mo regardless of file size.
  static Stream<EpgProgram> parseFile(String path) async* {
    const openTag = '<programme';
    const closeTag = '</programme>';
    final buf = StringBuffer();

    await for (final chunk in File(path)
        .openRead()
        .cast<List<int>>()
        .transform(utf8.decoder)) {
      buf.write(chunk);
      final text = buf.toString();
      var searchFrom = 0;

      // Extract every complete block available in the current buffer.
      while (true) {
        final open = text.indexOf(openTag, searchFrom);
        if (open < 0) {
          // No new block start: keep only the tail that could still be the
          // beginning of a partial '<programme' split across chunks.
          final tail = text.length - searchFrom > openTag.length
              ? text.substring(text.length - openTag.length)
              : text.substring(searchFrom.clamp(0, text.length));
          buf
            ..clear()
            ..write(tail);
          break;
        }
        // Guard: '<programmes' or similar must not match — next char must
        // be whitespace or '>'.
        final after = open + openTag.length;
        if (after < text.length) {
          final c = text.codeUnitAt(after);
          final okSep = c == 32 || c == 62 || c == 9 || c == 10 || c == 13;
          if (!okSep) {
            searchFrom = after;
            continue;
          }
        }
        final close = text.indexOf(closeTag, after);
        if (close < 0) {
          // Incomplete block — keep the buffer from its start onwards and
          // wait for the next chunk. Cap pathological growth on corrupt
          // input so memory stays bounded no matter what.
          final tail = text.substring(open);
          buf
            ..clear()
            ..write(tail.length > 4 * 1024 * 1024 ? '' : tail);
          break;
        }
        final end = close + closeTag.length;
        final program = _parseProgrammeBlock(text.substring(open, end));
        if (program != null) yield program;
        searchFrom = end;
      }
    }

    // Flush: parse whatever complete blocks remain in the tail buffer.
    final rest = buf.toString();
    var pos = 0;
    while (true) {
      final open = rest.indexOf(openTag, pos);
      if (open < 0) break;
      final close = rest.indexOf(closeTag, open);
      if (close < 0) break;
      final end = close + closeTag.length;
      final program = _parseProgrammeBlock(rest.substring(open, end));
      if (program != null) yield program;
      pos = end;
    }
  }

  static EpgProgram? _parseProgrammeBlock(String block) {
    try {
      final doc = XmlDocument.parse(block);
      final p = doc.rootElement;
      final channel = p.getAttribute('channel');
      final start = _parseTime(p.getAttribute('start'));
      final stop = _parseTime(p.getAttribute('stop'));
      if (channel == null || start == null || stop == null) return null;
      final title = p.findElements('title').firstOrNull?.innerText.trim() ?? '';
      if (title.isEmpty) return null;
      final desc = p.findElements('desc').firstOrNull?.innerText.trim() ?? '';
      return EpgProgram(
        channelKey: channel,
        start: start,
        stop: stop,
        title: title,
        description: desc.isEmpty ? null : desc,
      );
    } catch (_) {
      return null; // un bloc corrompu ne doit jamais arrêter le reste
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
