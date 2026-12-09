import 'dart:io';
import 'package:leo_iptv/core/xtream/xtream_client.dart';

void main() async {
  final client = XtreamClient(
    serverUrl: 'http://smartboxtv.us',
    username: Platform.environment['U'] ?? '',
    password: Platform.environment['P'] ?? '',
  );
  final sw = Stopwatch()..start();
  var n = 0;
  String? first, last;
  await for (final item in client.vodStreamItems()) {
    first ??= item.name;
    last = item.name;
    n++;
    if (n % 2000 == 0) stdout.write('\r$n films en ${sw.elapsed.inSeconds}s');
  }
  print('\nVOD: $n films en ${sw.elapsed.inSeconds}s — premier: $first | dernier: $last');
}
