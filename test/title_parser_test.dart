import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/services/filter/title_parser.dart';

void main() {
  const p = TitleParser();

  group('browser suffix stripping', () {
    test('firefox suffix', () {
      final r = p.parse('Example Domain — Mozilla Firefox');
      expect(r.titleText, 'Example Domain');
      expect(r.query, isNull);
    });

    test('chrome suffix', () {
      expect(p.parse('Example Domain - Google Chrome').titleText,
          'Example Domain');
    });

    test('librewolf suffix', () {
      expect(p.parse('Example Domain - LibreWolf').titleText, 'Example Domain');
    });
  });

  group('search query extraction', () {
    test('google search title yields query', () {
      final r = p.parse('riley re id - Google Search');
      expect(r.query, 'riley re id');
    });

    test('google search with browser suffix', () {
      final r = p.parse('naked girl - Google Search - Google Chrome');
      expect(r.query, 'naked girl');
    });

    test('startpage search title yields query', () {
      expect(p.parse('naked girl - Startpage').query, 'naked girl');
    });

    test('query is trimmed', () {
      expect(p.parse('  hot teen  - Google Search').query, 'hot teen');
    });
  });

  group('domain extraction', () {
    test('domain in title', () {
      expect(p.parse('Welcome — bad.example').domain, 'bad.example');
    });

    test('subdomain in title', () {
      expect(p.parse('Shop | sub.bad.example - Mozilla Firefox').domain,
          'sub.bad.example');
    });

    test('no domain', () {
      expect(p.parse('Weekly Report — Mozilla Firefox').domain, isNull);
    });

    test('file-extension lookalikes rejected', () {
      expect(p.parse('Download report-2024.pdf now').domain, isNull);
      expect(p.parse('See photo.png attached').domain, isNull);
    });

    test('version numbers rejected', () {
      expect(p.parse('Update 1.2.3 available').domain, isNull);
    });
  });

  group('titleText always present', () {
    test('plain title', () {
      expect(p.parse('hello world').titleText, 'hello world');
    });

    test('search title keeps full text', () {
      expect(p.parse('naked girl - Google Search').titleText,
          'naked girl - Google Search');
    });
  });
}
