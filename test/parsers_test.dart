import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:leo_iptv/core/m3u/m3u_parser.dart';
import 'package:leo_iptv/core/m3u/xmltv_parser.dart';
import 'package:leo_iptv/core/xtream/xtream_client.dart';
import 'package:leo_iptv/core/models/content.dart';

void main() {
  group('XtreamClient.normalizeServerUrl', () {
    test('adds missing scheme', () {
      expect(XtreamClient.normalizeServerUrl('example.com'),
          'http://example.com');
    });

    test('keeps port', () {
      expect(XtreamClient.normalizeServerUrl('example.com:8080'),
          'http://example.com:8080');
    });

    test('strips trailing path garbage', () {
      expect(XtreamClient.normalizeServerUrl('http://example.com/c/'),
          'http://example.com');
      expect(
          XtreamClient.normalizeServerUrl(
              'http://example.com:8080/player_api.php'),
          'http://example.com:8080');
    });

    test('keeps https', () {
      expect(XtreamClient.normalizeServerUrl('https://secure.tv'),
          'https://secure.tv');
    });

    test('handles whitespace and trailing slash', () {
      expect(XtreamClient.normalizeServerUrl('  example.com/  '),
          'http://example.com');
    });

    test('throws on empty', () {
      expect(() => XtreamClient.normalizeServerUrl(''),
          throwsFormatException);
    });
  });

  group('M3uParser', () {
    test('parses standard entries', () {
      const content = '''#EXTM3U
#EXTINF:-1 tvg-id="tf1.fr" tvg-logo="https://logo.fr/tf1.png" group-title="France",TF1
http://server.tv/live/user/pass/123.m3u8
#EXTINF:-1 group-title="Sport",beIN Sports 1
http://server.tv/live/user/pass/124.m3u8
''';
      final entries = M3uParser.parse(content);
      expect(entries, hasLength(2));
      expect(entries[0].name, 'TF1');
      expect(entries[0].groupTitle, 'France');
      expect(entries[0].logoUrl, 'https://logo.fr/tf1.png');
      expect(entries[0].tvgId, 'tf1.fr');
      expect(entries[1].name, 'beIN Sports 1');
    });

    test('tolerates missing header and CRLF', () {
      final entries = M3uParser.parse(
          '#EXTINF:-1,Chaine A\r\nhttp://x.tv/a.m3u8\r\n#EXTINF:-1,Chaine B\r\nhttp://x.tv/b.m3u8\r\n');
      expect(entries, hasLength(2));
      expect(entries[0].name, 'Chaine A');
    });

    test('tolerates CR-only line endings', () {
      final entries = M3uParser.parse(
          '#EXTINF:-1,Chaine A\rhttp://x.tv/a.m3u8\r');
      expect(entries, hasLength(1));
    });

    test('skips entries without valid URL but keeps the rest', () {
      final entries = M3uParser.parse('''#EXTM3U
#EXTINF:-1,Orphan
#EXTINF:-1,Valid
http://x.tv/valid.m3u8
''');
      expect(entries, hasLength(1));
      expect(entries[0].name, 'Valid');
    });

    test('derives a name from URL when missing', () {
      final entries = M3uParser.parse('http://x.tv/live/mychannel.ts\n');
      expect(entries, hasLength(1));
      expect(entries[0].name, 'mychannel.ts');
    });

    test('classifies content types heuristically', () {
      final items = M3uParser.toStreamItems([
        const M3uEntry(
            name: 'TF1',
            url: 'http://x.tv/live/u/p/1.m3u8',
            groupTitle: 'France'),
        const M3uEntry(
            name: 'Film X',
            url: 'http://x.tv/movie/u/p/99.mkv',
            groupTitle: 'VOD Films'),
        const M3uEntry(
            name: 'Serie Y',
            url: 'http://x.tv/series/u/p/98.mkv',
            groupTitle: 'Séries'),
      ]);
      expect(items[0].type, ContentType.live);
      expect(items[1].type, ContentType.movie);
      expect(items[2].type, ContentType.series);
    });

    test('handles large playlist quickly', () {
      final buf = StringBuffer('#EXTM3U\n');
      for (var i = 0; i < 10000; i++) {
        buf.writeln(
            '#EXTINF:-1 tvg-id="c$i" group-title="G${i % 50}",Channel $i');
        buf.writeln('http://x.tv/live/u/p/$i.m3u8');
      }
      final sw = Stopwatch()..start();
      final entries = M3uParser.parse(buf.toString());
      sw.stop();
      expect(entries, hasLength(10000));
      expect(sw.elapsedMilliseconds, lessThan(3000));
    });
  });

  group('XmltvParser', () {
    test('parses programmes with timezone', () {
      const xml = '''<?xml version="1.0" encoding="UTF-8"?>
<tv>
<channel id="tf1.fr"><display-name>TF1</display-name></channel>
<programme start="20261201180000 +0100" stop="20261201183000 +0100" channel="tf1.fr">
<title>Journal</title><desc>Le journal de 18h</desc>
</programme>
</tv>''';
      final programs = XmltvParser.parse(xml);
      expect(programs, hasLength(1));
      expect(programs[0].title, 'Journal');
      expect(programs[0].channelKey, 'tf1.fr');
      // 18:00 at +0100 = 17:00 UTC
      expect(programs[0].start.toUtc().hour, 17);
    });

    test('parses programmes without timezone', () {
      const xml =
          '<tv><programme start="20261201180000" stop="20261201183000" channel="c1"><title>X</title></programme></tv>';
      final programs = XmltvParser.parse(xml);
      expect(programs, hasLength(1));
    });

    test('returns empty on corrupt XML, never throws', () {
      expect(XmltvParser.parse('not xml at all <<<'), isEmpty);
    });
  });

  test('XmltvParser.parseStream parses lazily and never throws', () {
    const xml = """<?xml version="1.0"?>
<tv><programme start="20231201180000 +0100" stop="20231201183000 +0100" channel="tf1.fr">
<title>JT</title><desc>Infos</desc></programme>
<programme start="20231201183000 +0100" stop="20231201190000 +0100" channel="tf1.fr">
<title>Suite</title></programme></tv>""";
    final streamed = XmltvParser.parseStream(xml).toList();
    expect(streamed, hasLength(2));
    expect(streamed.first.title, 'JT');
    expect(streamed.first.description, 'Infos');
    expect(streamed.last.description, isNull);
    final corrupt = XmltvParser.parseStream('<tv><programme start=').toList();
    expect(corrupt, isEmpty);
  });

  test('XmltvParser.parseFile streams programmes from disk', () async {
    final tmp = File(
        '${Directory.systemTemp.path}/xmltv-parsefile-test-${DateTime.now().microsecondsSinceEpoch}.xml');
    // Blocs variés : CDATA, entités, desc manquante, programme invalide —
    // et volontairement du contenu avant/après pour tester le scan de blocs.
    await tmp.writeAsString('''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE tv SYSTEM "xmltv.dtd">
<tv generator-info-name="test">
<channel id="tf1.fr"><display-name>TF1</display-name></channel>
<programme start="20251210200000 +0100" stop="20251210210000 +0100" channel="tf1.fr">
<title lang="fr"><![CDATA[Film & « action »]]></title>
<desc lang="fr">Un film avec des accents éèê et une longue description</desc>
</programme>
<programme start="20251210210000 +0100" stop="20251210220000 +0100" channel="m6.fr">
<title>Autre émission</title>
</programme>
<programme start="BAD" stop="20251210220000 +0100" channel="broken.fr">
<title>Jamais émis — start invalide</title>
</programme>
</tv>''');
    final programs = await XmltvParser.parseFile(tmp.path).toList();
    await tmp.delete();
    expect(programs, hasLength(2));
    expect(programs.first.channelKey, 'tf1.fr');
    expect(programs.first.title, contains('action'));
    expect(programs.first.title, contains('&'));
    expect(programs.first.description, contains('accents éèê'));
    expect(programs.last.channelKey, 'm6.fr');
    expect(programs.last.description, isNull);
  });

  group('Xtream stream URL building', () {
    test('builds correct URLs', () {
      final client = XtreamClient(
          serverUrl: 'http://s.tv:8080', username: 'u', password: 'p');
      expect(client.liveUrl('123'),
          'http://s.tv:8080/live/u/p/123.m3u8');
      expect(client.vodUrl('45', extension: 'mkv'),
          'http://s.tv:8080/movie/u/p/45.mkv');
      expect(client.episodeUrl('67', extension: 'mp4'),
          'http://s.tv:8080/series/u/p/67.mp4');
    });
  });
}
