import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/services/filter/list_engine.dart';

const cats = {
  'EXPLICIT': {'porn', 'xxx', 'hardcore'},
  'NUDITY': {'naked', 'nude', 'topless'},
  'PERSON': {'girl', 'woman', 'teen', 'man'},
  'SEXUAL_INTENT': {'sexy', 'hot', 'cute'},
};

void main() {
  group('normalize', () {
    test('strips non-alphanumerics and lowercases', () {
      expect(normalize('riley re id'), 'rileyreid');
      expect(normalize('Riley-Reid'), 'rileyreid');
      expect(normalize('riley  reid'), 'rileyreid');
      expect(normalize('A1 B2'), 'a1b2');
      expect(normalize(''), '');
    });
  });

  group('levenshtein', () {
    test('distances', () {
      expect(levenshtein('rileyreid', 'rileyreid'), 0);
      expect(levenshtein('rileireid', 'rileyreid'), 1); // deletion
      expect(levenshtein('rileyreed', 'rileyreid'), 1); // substitution
      expect(levenshtein('kitten', 'sitting'), 3);
      expect(levenshtein('', 'abc'), 3);
    });
  });

  group('checkPornstar', () {
    test('exact match', () {
      final r = checkPornstar('riley re id', {'rileyreid', 'jessicabang'}, {});
      expect(r.blocked, isTrue);
      expect(r.rule, 'pornstar_exact');
      expect(r.matchedTerm, 'rileyreid');
    });

    test('fuzzy match (distance 1)', () {
      final r = checkPornstar('rilei reid', {'rileyreid'}, {});
      expect(r.blocked, isTrue);
      expect(r.rule, 'pornstar_fuzzy');
      expect(r.matchedTerm, 'rileyreid');
    });

    test('no match', () {
      final r = checkPornstar('weather today', {'rileyreid'}, {});
      expect(r.blocked, isFalse);
      expect(r.rule, '');
      expect(r.matchedTerm, '');
    });

    test('whitelist short-circuits', () {
      final r = checkPornstar('naked eye', {'nakedeye'}, {'nakedeye'});
      expect(r.blocked, isFalse);
    });

    test('length prefilter skips far entries', () {
      final r = checkPornstar('a', {'rileyreid'}, {});
      expect(r.blocked, isFalse);
    });
  });

  group('checkCategories', () {
    test('explicit alone blocks', () {
      final r = checkCategories('porn', cats, {});
      expect(r.blocked, isTrue);
      expect(r.rule, 'category_explicit');
      expect(r.matchedTerm, 'porn');
    });

    test('nudity + person blocks', () {
      final r = checkCategories('naked girl', cats, {});
      expect(r.blocked, isTrue);
      expect(r.rule, 'category_nudity_person');
      expect(r.matchedTerm, 'girl+naked');
    });

    test('nudity alone allows', () {
      expect(checkCategories('naked eye', cats, {}).blocked, isFalse);
    });

    test('person alone allows', () {
      expect(checkCategories('girl', cats, {}).blocked, isFalse);
    });

    test('sexual + person blocks', () {
      final a = checkCategories('sexy girl', cats, {});
      final b = checkCategories('hot teen', cats, {});
      expect(a.rule, 'category_sexual_person');
      expect(b.matchedTerm, 'teen+hot');
    });

    test('sexual alone allows', () {
      expect(checkCategories('hot coffee', cats, {}).blocked, isFalse);
    });

    test('nudity + sexual blocks', () {
      final r = checkCategories('naked sexy', cats, {});
      expect(r.rule, 'category_nudity_sexual');
      expect(r.matchedTerm, 'naked+sexy');
    });

    test('whitelist short-circuits', () {
      expect(checkCategories('naked eye', cats, {'nakedeye'}).blocked, isFalse);
    });
  });

  group('FilterState.decide', () {
    FilterState state() => const FilterState(
          pornstarSet: {'rileyreid'},
          categories: {
            'EXPLICIT': {'porn'},
            'NUDITY': {'naked'},
            'PERSON': {'girl'},
            'SEXUAL_INTENT': {'sexy'},
          },
          domainSet: {'pornhub.com'},
          whitelist: {'nakedeye'},
        );

    test('domain block wins', () {
      final r = state().decide(domain: 'pornhub.com');
      expect(r.blocked, isTrue);
      expect(r.rule, 'domain_block');
      expect(r.matchedTerm, 'pornhub.com');
    });

    test('query pornstar match', () {
      final r = state().decide(query: 'riley re id');
      expect(r.blocked, isTrue);
      expect(r.rule, 'pornstar_exact');
    });

    test('query category match', () {
      final r = state().decide(query: 'naked girl');
      expect(r.rule, 'category_nudity_person');
    });

    test('clean query allows', () {
      expect(state().decide(query: 'naked eye').blocked, isFalse);
    });

    test('nothing given allows', () {
      expect(state().decide().blocked, isFalse);
    });

    test('titleText runs categories only', () {
      expect(state().decide(titleText: 'naked girl photos').rule,
          'category_nudity_person');
      expect(state().decide(titleText: 'weekly report').blocked, isFalse);
    });

    test('query takes priority over titleText', () {
      expect(state().decide(query: 'weather', titleText: 'naked girl').blocked,
          isFalse);
    });
  });
}
