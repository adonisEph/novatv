import 'package:leo_iptv/core/parental/parental.dart';
void main() {
  final tests = {
    'For Adults': true, 'VOD | ADULT 4K': true, 'VOD | ADULT FHD': true,
    'XXX': true, 'xxx movies': true, 'ADULTE': true, '18+': true,
    'VOD | HENTAI': true, 'EROTIC HD': true, 'AF | AFRICA': false,
    'VOD | ADULTURE DOCUMENTAIRE': false, // hmm — cas limite
    'FR - CINE+': false, 'SRS | ARABIC': false, 'EN - Movies 2024': false,
    'Adulthood stories': false, 'SEXTAPE TV': true,
  };
  var fail = 0;
  tests.forEach((name, expected) {
    final got = ParentalControl.isAdultCategoryName(name);
    final ok = got == expected;
    if (!ok) fail++;
    print('${ok ? "OK " : "RATÉ"} [$name] → $got (attendu $expected)');
  });
  print(fail == 0 ? 'TOUS PASSENT' : '$fail échecs');
}
