import 'dart:io';
import 'package:leo_iptv/core/m3u/xmltv_parser.dart';
import 'package:leo_iptv/core/models/content.dart';

void main() async {
  final sw = Stopwatch()..start();
  var count = 0;
  var withDesc = 0;
  final channels = <String>{};
  EpgProgram? first, last;
  await for (final p in XmltvParser.parseFile('/tmp/real_epg.xml')) {
    count++;
    if (p.description != null) withDesc++;
    channels.add(p.channelKey);
    first ??= p;
    last = p;
    if (count == 1) {
      print('premier: [${p.channelKey}] "${p.title}" ${p.start} → ${p.stop}');
    }
  }
  print('total: $count programmes, ${channels.length} chaînes, $withDesc avec desc');
  print('durée: ${sw.elapsed.inSeconds}s');
  print('dernier: [${last?.channelKey}] "${last?.title}"');
}
