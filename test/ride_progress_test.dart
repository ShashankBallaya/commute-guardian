import 'package:commute_guardian/models/station.dart';
import 'package:commute_guardian/services/ride_progress.dart';
import 'package:flutter_test/flutter_test.dart';

/// OSM station-node coords, transcribed from assets/stations/mumbai_suburban.json
/// (the independent source of truth for expected values). Kalyan -> Digha ride order,
/// with Airoli kept one past the destination as the overshoot backstop.
///
/// The code is irrelevant to RideProgress, which keys off the station id, so these
/// fixtures just reuse the id.
Station _s(String id, String name, double lat, double lng, int radiusM) =>
    Station(
      id: id,
      code: id.toUpperCase(),
      name: name,
      nameHi: name,
      nameMr: name,
      lat: lat,
      lng: lng,
      radiusM: radiusM,
    );

final _chain = <Station>[
  _s('kalyan', 'Kalyan', 19.2358216, 73.1308101, 500),
  _s('thakurli', 'Thakurli', 19.22611, 73.09811, 400),
  _s('dombivli', 'Dombivli', 19.21815, 73.08673, 450),
  _s('kopar', 'Kopar', 19.21194, 73.07860, 400),
  _s('diva', 'Diva Junction', 19.1887564, 73.0414169, 400),
  _s('mumbra', 'Mumbra', 19.18979, 73.02325, 400),
  _s('kalwa', 'Kalwa', 19.1952243, 72.9963331, 400),
  _s('thane', 'Thane', 19.1864830, 72.9757664, 500),
  _s('digha', 'Digha Gaon', 19.1807762, 72.9944301, 350),
];

/// Airoli, one stop past Digha: the overshoot pin. It lives OUTSIDE the chain
/// (the chain ends at the destination) and is matched by proximity, the way
/// the planner now builds journeys.
final _airoli = _s('airoli', 'Airoli', 19.1585231, 72.9994023, 400);

/// The 18 Jul evening ride, Ghansoli toward Kalyan: the direction in which the
/// chain doubles back around the Thane creek V (in from Digha in the east, out
/// to Kalwa in the east again). The false-positive regression tests replay the
/// real fixes from that ride's logs.
final _returnChain = <Station>[
  _s('ghansoli', 'Ghansoli', 19.1163113, 73.0070197, 400),
  _s('rabale', 'Rabale', 19.1366355, 73.0027822, 400),
  _s('airoli', 'Airoli', 19.1585231, 72.9994023, 400),
  _s('digha', 'Digha Gaon', 19.1807762, 72.9944301, 350),
  _s('thane', 'Thane', 19.1864830, 72.9757664, 500),
  _s('kalwa', 'Kalwa', 19.1952243, 72.9963331, 400),
  _s('mumbra', 'Mumbra', 19.1899425, 73.0230752, 400),
  _s('diva', 'Diva Junction', 19.1887564, 73.0414169, 400),
  _s('kopar', 'Kopar', 19.2124230, 73.0788650, 400),
  _s('dombivli', 'Dombivli', 19.2180493, 73.0861355, 450),
  _s('thakurli', 'Thakurli', 19.2262813, 73.0980174, 400),
  _s('kalyan', 'Kalyan', 19.2358216, 73.1308101, 500),
];

RideProgress _returnRide() => RideProgress(
  chain: _returnChain,
  destinationStationId: 'kalyan',
  arrivalAnnouncements: const {
    'thane': 'You have reached Thane. Change here to the Central line.',
    'kalyan': 'You have arrived at your destination, Kalyan.',
  },
);

RideProgress _newRide() => RideProgress(
  chain: _chain,
  destinationStationId: 'digha',
  overshootStations: [_airoli],
  approachRadiusM: const {'thane': 1200, 'digha': 1000},
  arrivalAnnouncements: const {
    'thane': 'You have reached Thane. Change here for the Trans Harbour line.',
    'digha': 'You have arrived at your destination, Digha.',
  },
);

/// The Dadar walk pair, from the 28 Aug 2026 Kalyan to Churchgate ride. Both
/// halves sit on the chain because the rider passes through each: they alight
/// at Dadar Central and walk across the foot overbridge to Dadar Western.
///
/// THE TWO NODES ARE 205 m APART AND DADAR CENTRAL IS THE SOUTHERN ONE, which
/// the owner confirmed from the platforms themselves: the Central platforms end
/// 200 to 300 m further south than the Western ones. A train from Matunga
/// therefore reaches the FAR half of the pair, geometrically, before the near
/// one, and the 450 m fences overlap almost entirely.
final _dadarChain = <Station>[
  _s('sion', 'Sion', 19.0465213, 72.8632834, 350),
  _s('matunga', 'Matunga', 19.0274356, 72.8501467, 350),
  _s('dadar', 'Dadar Central', 19.0173761, 72.8430265, 450),
  _s('dadar_western', 'Dadar Western', 19.0192269, 72.8428479, 450),
  _s('prabhadevi', 'Prabhadevi', 19.0074717, 72.8358965, 350),
  _s('lower_parel', 'Lower Parel', 18.99568, 72.8302756, 350),
];

RideProgress _dadarRide() => RideProgress(
  chain: _dadarChain,
  destinationStationId: 'lower_parel',
  approachRadiusM: const {'dadar': 1200, 'lower_parel': 1000},
  arrivalAnnouncements: const {
    'dadar':
        'You have reached Dadar Central. Get off here and walk across the '
        'foot overbridge to Dadar Western.',
    'lower_parel': 'You have arrived at your destination, Lower Parel.',
  },
  walkInterchangeStationIds: const {'dadar'},
);

/// The same pair the other way round, as a Churchgate to Kalyan plan builds it:
/// the rider alights at Dadar Western and walks to Dadar Central. The far half
/// is the SOUTHERN node now, so a train coming up the Western line from
/// Prabhadevi reaches it first, and the failure mirrors.
final _dadarReturnChain = <Station>[
  _s('lower_parel', 'Lower Parel', 18.99568, 72.8302756, 350),
  _s('prabhadevi', 'Prabhadevi', 19.0074717, 72.8358965, 350),
  _s('dadar_western', 'Dadar Western', 19.0192269, 72.8428479, 450),
  _s('dadar', 'Dadar Central', 19.0173761, 72.8430265, 450),
  _s('matunga', 'Matunga', 19.0274356, 72.8501467, 350),
];

RideProgress _dadarReturnRide() => RideProgress(
  chain: _dadarReturnChain,
  destinationStationId: 'matunga',
  approachRadiusM: const {'dadar_western': 1200, 'matunga': 1000},
  arrivalAnnouncements: const {
    'dadar_western':
        'You have reached Dadar Western. Get off here and walk across the '
        'foot overbridge to Dadar Central.',
  },
  walkInterchangeStationIds: const {'dadar_western'},
);

/// The Central slow lines through Dadar, the four points the owner supplied on
/// 29 Aug 2026 after riding it. Ordered south-west to north-east, the way the
/// track runs toward Matunga.
const _dadarRails = [
  (19.017120, 72.842532),
  (19.018298, 72.843318),
  (19.018680, 72.843602),
  (19.019751, 72.844495),
];

RideProgress _dadarRideWithRails() => RideProgress(
  chain: _dadarChain,
  destinationStationId: 'lower_parel',
  approachRadiusM: const {'dadar': 1200, 'lower_parel': 1000},
  arrivalAnnouncements: const {
    'dadar':
        'You have reached Dadar Central. Get off here and walk across the '
        'foot overbridge to Dadar Western.',
    'dadar_western':
        'You are at Dadar Western. Take the Western train towards Churchgate.',
    'lower_parel': 'You have arrived at your destination, Lower Parel.',
  },
  walkInterchangeStationIds: const {'dadar'},
  walkCrossings: const {'dadar': _dadarRails},
);

/// Ghatkopar to Chembur over the Kurla change, the leg that produced the
/// 5 Sep 2026 false pass. Coordinates transcribed from
/// assets/stations/mumbai_suburban.json.
///
/// THE SHAPE THAT MATTERS is the Kurla to Tilak Nagar leg: 1167 m long and
/// almost due east, with a northward component of barely 56 m. A fix far to
/// the NORTH, on the Central main the rider never left, projects onto that
/// sliver of northward leg and reads as "beyond Tilak Nagar".
final _kurlaChain = <Station>[
  _s('ghatkopar', 'Ghatkopar', 19.0856928, 72.9083668, 400),
  _s('vidyavihar', 'Vidyavihar', 19.0795422, 72.8971169, 350),
  _s('kurla', 'Kurla', 19.0652797, 72.8793805, 450),
  _s('tilak_nagar', 'Tilak Nagar', 19.0657855, 72.8904702, 350),
  _s('chembur', 'Chembur', 19.0626319, 72.9011399, 400),
];

RideProgress _kurlaRide() => RideProgress(
  chain: _kurlaChain,
  destinationStationId: 'chembur',
  approachRadiusM: const {'kurla': 1200, 'chembur': 1000},
  arrivalAnnouncements: const {
    'kurla': 'You have reached Kurla. Change here to the Harbour line.',
    'chembur': 'You have arrived at your destination, Chembur.',
  },
);

void main() {
  group('standing in a station is not the same as being past it', () {
    // THE 9 AUG 2026 RIDE FOUND THIS ON THE SCREEN, not in a log. The train sat
    // at Vithalwadi and Screen 4 drew the rider between Vithalwadi and
    // Ulhasnagar, because reachedIndex is the only thing this engine published
    // and that one number answers both questions with the same value.

    test('a fix inside the reached station says so', () {
      final ride = _newRide();
      expect(ride.atReachedStation, isFalse, reason: 'nothing localised yet');

      ride.onFix(lat: 19.2358216, lng: 73.1308101, accuracyM: 20);

      expect(ride.reachedIndex, 0);
      expect(ride.atReachedStation, isTrue);
    });

    test('a fix between two stations does not', () {
      final ride = _newRide();
      ride.onFix(lat: 19.2358216, lng: 73.1308101, accuracyM: 20);

      // Roughly halfway from Kalyan to Thakurli, outside both fences.
      ride.onFix(lat: 19.2310, lng: 73.1140, accuracyM: 20);

      expect(
        ride.reachedIndex,
        0,
        reason: 'still Kalyan: nothing new has been reached',
      );
      expect(
        ride.atReachedStation,
        isFalse,
        reason: 'the train has left the platform, and the screen must say so',
      );
    });

    test('an unusable fix leaves the answer alone', () {
      final ride = _newRide();
      ride.onFix(lat: 19.2358216, lng: 73.1308101, accuracyM: 20);
      expect(ride.atReachedStation, isTrue);

      // An accuracy blackout says nothing about where the rider is standing,
      // so it must not claim they walked off the platform.
      ride.onFix(lat: 19.2310, lng: 73.1140, accuracyM: 400);

      expect(ride.atReachedStation, isTrue);
    });

    test('a fix inside a station BEHIND the reached one does not claim it', () {
      // The guard that makes this a boolean about the REACHED station rather
      // than an index of its own, and the reason the test exists at all: a
      // plain "inside some fence" answer passes every other test here while
      // being wrong exactly once, which is the shape that ships.
      //
      // The chain only ratchets forward, so a fix back at Thakurli leaves
      // reachedIndex on Dombivli. Answering "yes, at a station" would put the
      // rider's marker on Dombivli while they are standing in Thakurli.
      final ride = _newRide();
      ride.onFix(lat: 19.2358216, lng: 73.1308101, accuracyM: 20);
      ride.onFix(lat: 19.22611, lng: 73.09811, accuracyM: 20);
      ride.onFix(lat: 19.21815, lng: 73.08673, accuracyM: 20);
      expect(ride.reachedIndex, 2);
      expect(ride.atReachedStation, isTrue);

      ride.onFix(lat: 19.22611, lng: 73.09811, accuracyM: 20);

      expect(ride.reachedIndex, 2, reason: 'the chain never walks back');
      expect(ride.atReachedStation, isFalse);
    });

    test('arriving at the next station moves it along', () {
      final ride = _newRide();
      ride.onFix(lat: 19.2358216, lng: 73.1308101, accuracyM: 20);
      ride.onFix(lat: 19.2310, lng: 73.1140, accuracyM: 20);
      ride.onFix(lat: 19.22611, lng: 73.09811, accuracyM: 20);

      expect(ride.reachedIndex, 1);
      expect(ride.atReachedStation, isTrue);
    });
  });

  test('a fix outside every fence returns no announcements', () {
    final ride = _newRide();

    // Mid-sea point off the Mumbai coast, far from any station on the chain.
    final result = ride.onFix(lat: 18.9000, lng: 72.7000, accuracyM: 20);

    expect(result, isEmpty);
  });

  test('a fix inside the first station returns one arrival for it', () {
    final ride = _newRide();

    // At Kalyan platform (the chain origin).
    final result = ride.onFix(lat: 19.2358216, lng: 73.1308101, accuracyM: 20);

    expect(result, hasLength(1));
    expect(result.single.stationId, 'kalyan');
    expect(result.single.kind, AnnouncementKind.arrival);
  });

  test('a station already arrived is not announced again', () {
    final ride = _newRide();

    ride.onFix(lat: 19.2358216, lng: 73.1308101, accuracyM: 20);
    // Still sitting at Kalyan a moment later.
    final second = ride.onFix(lat: 19.2358216, lng: 73.1308101, accuracyM: 20);

    expect(second, isEmpty);
  });

  test(
    'a two-stage station announces approach on the outer fence, then arrival',
    () {
      final ride = _newRide();

      // ~850 m short of Thane: inside the 1200 m approach fence, outside the
      // 500 m inner fence (the real iPhone approach-trigger fix from the log).
      final approach = ride.onFix(lat: 19.18867, lng: 72.98350, accuracyM: 30);
      expect(approach, hasLength(1));
      expect(approach.single.stationId, 'thane');
      expect(approach.single.kind, AnnouncementKind.approach);

      // Now at the Thane platform: inside the inner fence.
      final arrival = ride.onFix(
        lat: 19.1864830,
        lng: 72.9757664,
        accuracyM: 20,
      );
      expect(arrival, hasLength(1));
      expect(arrival.single.stationId, 'thane');
      expect(arrival.single.kind, AnnouncementKind.arrival);
    },
  );

  test(
    'approaching Thane from Kalwa does not count as having passed Thane',
    () {
      final ride = _newRide();

      // Established at Kalwa, the station before the interchange.
      ride.onFix(lat: 19.1952243, lng: 72.9963331, accuracyM: 20);

      // The real 12 Jul fix (both phones) at which the ride wrongly spoke the
      // full "You have reached Thane, get off the train" script: still 1.19 km
      // SHORT of Thane, on the Kalwa approach. The chain doubles back at Thane
      // (in from the east on the Central line, out to the east again toward
      // Digha), so a fix short of Thane sits on the same side as the next
      // station and must not be mistaken for one past it.
      final result = ride.onFix(lat: 19.18931, lng: 72.98669, accuracyM: 10);

      expect(
        result.where((a) => a.kind == AnnouncementKind.arrival),
        isEmpty,
        reason: 'the train is 1.19 km short of Thane; it has not arrived',
      );
      expect(result, hasLength(1));
      expect(result.single.stationId, 'thane');
      expect(result.single.kind, AnnouncementKind.approach);

      // Pulling into the Thane platform is what announces the interchange.
      final arrival = ride.onFix(
        lat: 19.1864830,
        lng: 72.9757664,
        accuracyM: 20,
      );
      expect(arrival, hasLength(1));
      expect(arrival.single.stationId, 'thane');
      expect(arrival.single.kind, AnnouncementKind.arrival);
    },
  );

  test(
    'a fence jumped between fixes still announces, late (Kalwa backstop)',
    () {
      final ride = _newRide();

      // Established at Mumbra.
      ride.onFix(lat: 19.18979, lng: 73.02325, accuracyM: 20);

      // Next usable fix is already ~800 m past Kalwa toward Thane (the real
      // OnePlus 3 min 12 s gap): never inside Kalwa's 400 m fence.
      final result = ride.onFix(lat: 19.19090, lng: 72.99028, accuracyM: 30);

      expect(
        result.map((a) => a.stationId),
        contains('kalwa'),
        reason:
            'Kalwa was jumped by the native engine; the backstop must catch it',
      );
      // Spoken as history, not as a live claim: the train is provably beyond
      // Kalwa, and "Now approaching Kalwa" here misled on the 13 Jul ride.
      final kalwa = result.firstWhere((a) => a.stationId == 'kalwa');
      expect(kalwa.kind, AnnouncementKind.passed);
      expect(kalwa.text, 'You have passed Kalwa.');
    },
  );

  test('catching up several stations speaks the jumped ones as passed and the '
      'one the train is at normally (13 Jul blackout)', () {
    final ride = _newRide();

    // Established at Kalyan, then a GPS blackout: the next usable fix lands
    // inside the Dombivli fence, two stations later (the real 3T pattern from
    // the 13 Jul return leg, where Kalwa and Mumbra played back-to-back).
    ride.onFix(lat: 19.2358216, lng: 73.1308101, accuracyM: 20);
    final result = ride.onFix(lat: 19.21815, lng: 73.08673, accuracyM: 30);

    expect(result, hasLength(2));
    expect(result[0].stationId, 'thakurli');
    expect(result[0].kind, AnnouncementKind.passed);
    expect(result[0].text, 'You have passed Thakurli.');
    expect(result[1].stationId, 'dombivli');
    expect(
      result[1].kind,
      AnnouncementKind.arrival,
      reason: 'the train really is at Dombivli, so the live text is honest',
    );
  });

  test('a low-accuracy fix is ignored and does not advance progress', () {
    final ride = _newRide();
    ride.onFix(
      lat: 19.18979,
      lng: 73.02325,
      accuracyM: 20,
    ); // established at Mumbra

    // A blackout fix sitting on Kalwa but with 600 m accuracy: rejected.
    final blackout = ride.onFix(
      lat: 19.1952243,
      lng: 72.9963331,
      accuracyM: 600,
    );
    expect(blackout, isEmpty);

    // A good fix at Kalwa now still announces it, proving the blackout fix
    // neither announced Kalwa nor advanced the reached pointer past it.
    final good = ride.onFix(lat: 19.1952243, lng: 72.9963331, accuracyM: 20);
    expect(good.map((a) => a.stationId), contains('kalwa'));
  });

  test('an implausible position jump is ignored (Bangalore outlier)', () {
    final ride = _newRide();
    ride.onFix(
      lat: 19.18979,
      lng: 73.02325,
      accuracyM: 20,
    ); // established at Mumbra

    // The real Android log spike: a confident (98 m) fix ~840 km away.
    final outlier = ride.onFix(lat: 12.65091, lng: 77.21702, accuracyM: 98);
    expect(outlier, isEmpty);

    // Progress is intact: the next real fix at Kalwa still announces it.
    final good = ride.onFix(lat: 19.1952243, lng: 72.9963331, accuracyM: 20);
    expect(good.map((a) => a.stationId), contains('kalwa'));
  });

  test('a single eliminative fix cannot mark a station passed '
      '(18 Jul false positive)', () {
    final ride = _returnRide();

    // Established at Digha by the real native-fence fix (iPhone, 21:14:58).
    final atDigha = ride.onFix(lat: 19.17772, lng: 72.99391, accuracyM: 14);
    expect(atDigha.map((a) => a.stationId), contains('digha'));

    // The real false-positive fix (iPhone, 21:18:51): 143 m claimed accuracy,
    // actually ~460 m off any track, nearest to Kalwa but not beyond it. The
    // old n - 1 fallback inferred "past Thane" from it and spoke a passed
    // announcement for an interchange the train had not reached, which then
    // deduped the real arrival into silence. Elimination alone must not pass
    // a station on one fix.
    final falseFix = ride.onFix(lat: 19.19028, lng: 72.99541, accuracyM: 143);
    expect(
      falseFix,
      isEmpty,
      reason: 'one eliminative fix must wait for corroboration',
    );

    // The real next fix (21:18:59, 28 m) is back inside the Digha fence: it
    // contradicts the pending claim, which must be discarded, not spoken.
    final contradiction = ride.onFix(
      lat: 19.18021,
      lng: 72.99507,
      accuracyM: 28,
    );
    expect(contradiction, isEmpty);

    // The train then really reaches Thane (the real ENTER fix, 21:21:26).
    // This is the announcement the false positive silenced on the ride: the
    // interchange script must survive.
    final arrival = ride.onFix(lat: 19.18742, lng: 72.98037, accuracyM: 29);
    expect(arrival, hasLength(1));
    expect(arrival.single.stationId, 'thane');
    expect(arrival.single.kind, AnnouncementKind.arrival);
    expect(
      arrival.single.text,
      'You have reached Thane. Change here to the Central line.',
    );
  });

  test('agreeing on-track fixes on the Digha to Thane curve still cannot '
      'pass Thane (18 Jul systematic case)', () {
    final ride = _returnRide();

    // Established at Digha.
    ride.onFix(lat: 19.17772, lng: 72.99391, accuracyM: 14);

    // The real 21:19:00 to 21:19:01 iPhone fixes: the train genuinely on the
    // Digha to Thane track, moving at 5.5 m/s, where the rail curve swings
    // closer to Kalwa across the creek than to either Digha or Thane. Two
    // honest consecutive fixes agree on "nearest Kalwa, approaching", so
    // corroboration alone cannot reject the inference; only the per-station
    // check can: neither fix is beyond Thane along Thane's own inbound leg,
    // so Thane must not be declared passed.
    final first = ride.onFix(lat: 19.19025, lng: 72.99497, accuracyM: 61);
    final second = ride.onFix(lat: 19.19028, lng: 72.99495, accuracyM: 39);
    expect(first, isEmpty);
    expect(
      second,
      isEmpty,
      reason: 'the fix is not beyond Thane, so Thane is not passed',
    );

    // The real arrival then speaks the interchange script.
    final arrival = ride.onFix(lat: 19.18742, lng: 72.98037, accuracyM: 29);
    expect(arrival, hasLength(1));
    expect(arrival.single.stationId, 'thane');
    expect(arrival.single.kind, AnnouncementKind.arrival);
  });

  test('two agreeing eliminative fixes emit the catch-up '
      '(Rabale, 18 Jul)', () {
    final ride = _returnRide();

    // Established at Ghansoli (the real ride start fix).
    ride.onFix(lat: 19.11671, lng: 73.00683, accuracyM: 20);

    // A 5 min blackout jumped the Rabale fence. The first usable fix (the
    // real 3T fix, 21:10:56) is between Rabale and Airoli, nearest Airoli but
    // not beyond it, so "past Rabale" rests on elimination: held one fix.
    final first = ride.onFix(lat: 19.15122, lng: 73.00109, accuracyM: 110);
    expect(first, isEmpty);

    // The next fix (the real 21:11:09 one) agrees the train has moved on:
    // the catch-up speaks now, 13 s later than the old single-fix behavior.
    final second = ride.onFix(lat: 19.15258, lng: 72.99959, accuracyM: 104);
    expect(second.map((a) => a.stationId), contains('rabale'));
    final rabale = second.firstWhere((a) => a.stationId == 'rabale');
    expect(rabale.kind, AnnouncementKind.passed);
  });

  test('an eliminative claim that walks BACK is not corroboration; the '
      'weaker claim is held instead', () {
    final ride = _returnRide();
    ride.onFix(lat: 19.11671, lng: 73.00683, accuracyM: 20);

    // The same held Rabale claim as the test above.
    expect(ride.onFix(lat: 19.15122, lng: 73.00109, accuracyM: 110), isEmpty);

    // Now a fix that reads EARLIER on the chain, back toward Ghansoli. It is
    // eliminative too, so before this fix any second eliminative claim
    // released the held one. A fix that disagrees about how far the train
    // has come is not agreement, so nothing may speak yet.
    final backwards = ride.onFix(lat: 19.12300, lng: 73.00600, accuracyM: 120);
    expect(
      backwards.map((a) => a.stationId),
      isNot(contains('rabale')),
      reason: 'a claim walking back must not release the held claim',
    );
  });

  test('a catch-up with direct evidence still fires on a single fix '
      '(Thakurli wake trigger, 18 Jul)', () {
    final ride = _returnRide();

    // Established at Dombivli by the real native-fence fix.
    ride.onFix(lat: 19.21825, lng: 73.08693, accuracyM: 56);

    // The real 3T catch-up fix (21:56:40): past Thakurli along its inbound
    // leg. Direct geometric evidence, so it must NOT wait for corroboration:
    // this very announcement armed the destination wake ladder on the ride,
    // and delaying it delays the ladder.
    final result = ride.onFix(lat: 19.22682, lng: 73.10193, accuracyM: 56);
    expect(result.map((a) => a.stationId), contains('thakurli'));
    final thakurli = result.firstWhere((a) => a.stationId == 'thakurli');
    expect(thakurli.kind, AnnouncementKind.passed);
  });

  test('reaching the overshoot pin past the destination is an overshoot '
      'warning', () {
    final ride = _newRide();
    ride.onFix(
      lat: 19.1807762,
      lng: 72.9944301,
      accuracyM: 20,
    ); // at Digha (destination)

    // Rode on to Airoli, the pin one past the alighting point.
    final result = ride.onFix(lat: 19.1585231, lng: 72.9994023, accuracyM: 20);

    expect(result.map((a) => a.stationId), contains('airoli'));
    final airoli = result.firstWhere((a) => a.stationId == 'airoli');
    expect(airoli.kind, AnnouncementKind.overshoot);
    // The warning fires as the train reaches the station, so it must tell the
    // rider to get off HERE, by name. "Alight at the next station" reads as an
    // instruction to stay on for one more stop.
    expect(
      airoli.text,
      'You have passed your stop. It is alright. Please alight here, at Airoli.',
    );
  });

  test('a TERMINUS destination is netted on whichever branch the train took '
      '(Kalyan, the 13 Jul known gap)', () {
    // The trunk ends at Kalyan, so a sleeping rider continues onto the Kasara
    // branch (Shahad) or the Karjat branch (Vithalwadi) and until now got no
    // warning on either. Both are pinned; the train takes exactly one.
    //
    // Coords are OSM station nodes from the bundled JSON, the independent
    // source of truth.
    final shahad = _s('shahad', 'Shahad', 19.2435838, 73.1580746, 350);
    final vithalwadi = _s(
      'vithalwadi',
      'Vithalwadi',
      19.2284195,
      73.1491076,
      400,
    );

    RideProgress terminusRide() => RideProgress(
      chain: [
        _s('thane', 'Thane', 19.1864830, 72.9757664, 500),
        _s('kalwa', 'Kalwa', 19.1952243, 72.9963331, 400),
        _s('thakurli', 'Thakurli', 19.2262813, 73.0980174, 400),
        _s('kalyan', 'Kalyan', 19.2358216, 73.1308101, 500),
      ],
      destinationStationId: 'kalyan',
      overshootStations: [shahad, vithalwadi],
    );

    // Kasara branch: the rider wakes in Shahad.
    final kasaraRide = terminusRide();
    kasaraRide.onFix(lat: 19.2358216, lng: 73.1308101, accuracyM: 20); // Kalyan
    final atShahad = kasaraRide.onFix(
      lat: 19.2435838,
      lng: 73.1580746,
      accuracyM: 20,
    );
    final shahadWarning = atShahad.firstWhere((a) => a.stationId == 'shahad');
    expect(shahadWarning.kind, AnnouncementKind.overshoot);
    expect(
      shahadWarning.text,
      'You have passed your stop. It is alright. Please alight here, at Shahad.',
    );

    // Karjat branch: a different train, the other pin, same protection.
    final karjatRide = terminusRide();
    karjatRide.onFix(lat: 19.2358216, lng: 73.1308101, accuracyM: 20); // Kalyan
    final atVithalwadi = karjatRide.onFix(
      lat: 19.2284195,
      lng: 73.1491076,
      accuracyM: 20,
    );
    final vithalwadiWarning = atVithalwadi.firstWhere(
      (a) => a.stationId == 'vithalwadi',
    );
    expect(vithalwadiWarning.kind, AnnouncementKind.overshoot);
    expect(
      vithalwadiWarning.text,
      'You have passed your stop. It is alright. Please alight here, at '
      'Vithalwadi.',
    );
  });

  test('an overshoot pin never moves chain progress (the divergent-branch '
      'guard)', () {
    // The two Kalyan pins sit on branches that fan apart. If a pin could act
    // as a chain slot, a fix near one would project the train past stations it
    // has not reached, which is the 18 Jul false "You have passed Thane" bug
    // class. Pins are proximity-only, so a pin fix must announce the overshoot
    // and nothing else.
    final ride = RideProgress(
      chain: [
        _s('thane', 'Thane', 19.1864830, 72.9757664, 500),
        _s('kalwa', 'Kalwa', 19.1952243, 72.9963331, 400),
        _s('thakurli', 'Thakurli', 19.2262813, 73.0980174, 400),
        _s('kalyan', 'Kalyan', 19.2358216, 73.1308101, 500),
      ],
      destinationStationId: 'kalyan',
      overshootStations: [_s('shahad', 'Shahad', 19.2435838, 73.1580746, 350)],
    );
    ride.onFix(lat: 19.1864830, lng: 72.9757664, accuracyM: 20); // at Thane

    final atShahad = ride.onFix(
      lat: 19.2435838,
      lng: 73.1580746,
      accuracyM: 20,
    );

    // It must warn, and it must NOT invent arrivals for Kalwa, Thakurli or
    // Kalyan, which the train did pass but which no fix ever evidenced.
    expect(atShahad.map((a) => a.stationId), ['shahad']);
  });

  group('a resumed ride picks the chain up where the train is', () {
    // THE PROOF THAT RESUME NEEDS NO SEEDED INDEX. A ride the OS killed is
    // resumed by starting the ORIGINAL journey again, which builds a fresh
    // engine with reachedIndex at -1. The worry was that the fresh engine would
    // replay every station already behind the rider, into an earphone, on a
    // moving train. It cannot: the first fix only localises. Written down as a
    // test because the resume path depends on it and nothing else states it.

    test('a fresh engine joined mid-chain announces no station it missed', () {
      final ride = _newRide();

      // The rider is at Mumbra, five stations into a nine-station chain, which
      // is where the app was killed.
      final spoken = ride.onFix(lat: 19.18979, lng: 73.02325, accuracyM: 20);

      expect(
        spoken.map((a) => a.stationId),
        ['mumbra'],
        reason: 'the station they are AT, and none of the four behind it',
      );
      expect(ride.reachedIndex, 5);
      expect(ride.atReachedStation, isTrue);
    });

    test('and it still announces everything still ahead', () {
      // The other half, and the one that matters to a sleeping rider: joining
      // late must not cost them the rest of the journey.
      final ride = _newRide();
      ride.onFix(lat: 19.18979, lng: 73.02325, accuracyM: 20); // Mumbra

      final atThane = ride.onFix(
        lat: 19.1864830,
        lng: 72.9757664,
        accuracyM: 20,
      );

      expect(atThane.map((a) => a.stationId), contains('thane'));
      expect(ride.reachedIndex, 7);
    });
  });

  group('a walk interchange is one place until the rider alights', () {
    // THE 28 AUG 2026 RIDE, and both phones did it in the same second. At
    // 19:56:17, a full 12 seconds before entering the first Dadar fence and 23
    // before the second, the app said "You have passed Dadar Central" and "You
    // have passed Dadar Western" to a rider who still had to get off at Dadar.
    // The real arrival was deduped into silence behind them.
    //
    // Two things did it, and either alone is enough: Dadar Western's own
    // inbound leg is the WALK from Dadar Central, which points north while the
    // train runs south, so every fix on the approach read as beyond it; and its
    // 450 m fence reaches back over a platform the train has not drawn into.

    test('the approach from Matunga passes neither half of the pair', () {
      final ride = _dadarRide();
      // 19:55:03, pulling into Matunga.
      ride.onFix(lat: 19.02999, lng: 72.85197, accuracyM: 14);

      // 19:56:15, then 19:56:17.034002: the exact fix that spoke both false
      // claims one millisecond later. 751 m short of Dadar Central, and nearer
      // to Dadar Western (591 m) than to Matunga (607 m), which is the moment
      // the far half takes over as nearest.
      final justBefore = ride.onFix(
        lat: 19.02301,
        lng: 72.84727,
        accuracyM: 31,
      );
      final atTheFailure = ride.onFix(
        lat: 19.02292,
        lng: 72.84690,
        accuracyM: 76,
      );

      expect(
        [
          ...justBefore,
          ...atTheFailure,
        ].where((a) => a.kind == AnnouncementKind.passed),
        isEmpty,
        reason: 'the train has passed nothing; it is still on its way in',
      );
      expect(
        ride.reachedIndex,
        1,
        reason: 'Matunga is still the last station the train provably reached',
      );
    });

    test('and it gets the heads-up for the platform it is arriving at', () {
      // The far half must not merely be silent, it must not STEAL the
      // announcement either: a rider with a train to change off has to hear
      // Dadar Central coming while there is still time to stand up.
      final ride = _dadarRide();
      ride.onFix(lat: 19.02999, lng: 72.85197, accuracyM: 14);

      ride.onFix(lat: 19.02301, lng: 72.84727, accuracyM: 31);
      final approaching = ride.onFix(
        lat: 19.02292,
        lng: 72.84690,
        accuracyM: 76,
      );

      expect(approaching.map((a) => a.stationId), ['dadar']);
      expect(approaching.single.kind, AnnouncementKind.approach);
    });

    test('the near half announces when the train draws into it', () {
      final ride = _dadarRide();
      ride.onFix(lat: 19.02999, lng: 72.85197, accuracyM: 14);
      ride.onFix(lat: 19.02292, lng: 72.84690, accuracyM: 76);

      // 19:56:45, 366 m out and inside the Dadar Central fence.
      final arriving = ride.onFix(lat: 19.02005, lng: 72.84518, accuracyM: 20);

      expect(arriving.single.stationId, 'dadar');
      expect(arriving.single.kind, AnnouncementKind.arrival);
      expect(
        arriving.single.text,
        startsWith('You have reached Dadar Central'),
        reason: 'the interchange script, which the false pass used to eat',
      );
    });

    test('standing on the near platform does not pass the far one', () {
      // 19:57:40, on the Dadar Central platform, which is INSIDE the Dadar
      // Western fence and always was. The block has lifted by now, so this is
      // the walk leg doing its own job: the far half is behind a rider only
      // once they have crossed the bridge.
      final ride = _dadarRide();
      ride.onFix(lat: 19.02999, lng: 72.85197, accuracyM: 14);
      ride.onFix(lat: 19.02292, lng: 72.84690, accuracyM: 76);
      ride.onFix(lat: 19.02005, lng: 72.84518, accuracyM: 20);

      final onThePlatform = ride.onFix(
        lat: 19.01704,
        lng: 72.84283,
        accuracyM: 75,
      );

      expect(onThePlatform, isEmpty);
      expect(ride.reachedIndex, 2, reason: 'Dadar Central, not Dadar Western');
    });

    test('and the chain still carries on through the pair', () {
      // 20:07:44, the real Prabhadevi arrival on the Western train. Dadar
      // Western was never announced on its own (the walk happened during a
      // 149 km accuracy blackout), so it catches up in the past tense here,
      // which is the behaviour the backstop exists for.
      final ride = _dadarRide();
      ride.onFix(lat: 19.02999, lng: 72.85197, accuracyM: 14);
      ride.onFix(lat: 19.02292, lng: 72.84690, accuracyM: 76);
      ride.onFix(lat: 19.02005, lng: 72.84518, accuracyM: 20);
      ride.onFix(lat: 19.01704, lng: 72.84283, accuracyM: 75);

      final atPrabhadevi = ride.onFix(
        lat: 19.01007,
        lng: 72.83745,
        accuracyM: 8,
      );

      expect(atPrabhadevi.map((a) => a.stationId), [
        'dadar_western',
        'prabhadevi',
      ]);
      expect(atPrabhadevi.first.kind, AnnouncementKind.passed);
      expect(atPrabhadevi.last.kind, AnnouncementKind.arrival);
      expect(ride.reachedIndex, 4);
    });

    test('the pair mirrors: coming up the Western line, Dadar Central waits '
        'for Dadar Western', () {
      // The other direction, where the FAR half is the southern node and a
      // northbound train is inside its fence 586 m before reaching the
      // platform the rider must alight at. The fix is a real point on the
      // Western track from the same ride (20:07:12); which way a train is
      // travelling over it is not something a fix records.
      final ride = _dadarReturnRide();
      ride.onFix(lat: 19.0074717, lng: 72.8358965, accuracyM: 20); // Prabhadevi

      final approaching = ride.onFix(
        lat: 19.01467,
        lng: 72.84019,
        accuracyM: 14,
      );

      expect(
        approaching.where((a) => a.kind == AnnouncementKind.passed),
        isEmpty,
        reason: 'Dadar Western is still ahead of the train, not behind it',
      );
      expect(approaching.map((a) => a.stationId), ['dadar_western']);
      expect(approaching.single.kind, AnnouncementKind.approach);
      expect(ride.reachedIndex, 1);
    });
  });

  group('the far half is not yours until you have crossed the rails', () {
    // The owner's own idea, and the 28 Aug ride measured it. Proximity cannot
    // separate two platforms behind 450 m fences 207 m apart: the phone never
    // came within 88 m of the Dadar Western node, because he waited at the
    // south end of the platform. WHICH SIDE OF THE RAILS he stood on separated
    // them with nothing in between. 139 fixes on the Central platform never
    // passed +1 m, and 238 fixes at Dadar Western never came below +58 m, so
    // the boundary sits at +30 m with about 29 m clear on each side.

    /// The run in from Matunga and the arrival at Dadar Central, replayed from
    /// the ride so every test below starts where the rider really was.
    RideProgress arrivedAtDadarCentral() {
      final ride = _dadarRideWithRails();
      ride.onFix(lat: 19.02999, lng: 72.85197, accuracyM: 14); // Matunga
      ride.onFix(lat: 19.02292, lng: 72.84690, accuracyM: 76); // 19:56:17
      ride.onFix(lat: 19.02005, lng: 72.84518, accuracyM: 20); // 19:56:45
      return ride;
    }

    test('a train still drawing in does not reach the far platform', () {
      // 19:56:39, 311 m from Dadar Western and nearer to it than to Dadar
      // Central, which is exactly how the far half used to steal the arrival.
      // It is 31 m on the CENTRAL side of the rails, so it has crossed nothing.
      final ride = _dadarRideWithRails();
      ride.onFix(lat: 19.02999, lng: 72.85197, accuracyM: 14);
      ride.onFix(lat: 19.02292, lng: 72.84690, accuracyM: 76);

      final drawingIn = ride.onFix(lat: 19.02066, lng: 72.84552, accuracyM: 13);

      expect(
        drawingIn.map((a) => a.stationId),
        isNot(contains('dadar_western')),
      );
    });

    test('standing on the Central platform is not being across', () {
      // 20:00:37, on foot but still 10 m short of the boundary.
      final ride = arrivedAtDadarCentral();

      final notYet = ride.onFix(lat: 19.01728, lng: 72.84254, accuracyM: 25);

      expect(notYet, isEmpty);
      expect(ride.reachedIndex, 2, reason: 'still Dadar Central');
    });

    test('crossing the rails is what announces Dadar Western', () {
      // 20:02:45, over the bridge and on the Western platform.
      final ride = arrivedAtDadarCentral();
      ride.onFix(lat: 19.01728, lng: 72.84254, accuracyM: 25);

      final across = ride.onFix(lat: 19.01826, lng: 72.84234, accuracyM: 14);

      expect(across.single.stationId, 'dadar_western');
      expect(
        across.single.text,
        startsWith('You are at Dadar Western'),
        reason: 'a confirmation, not an arrival: the rider walked here',
      );
      expect(ride.reachedIndex, 3);
    });

    test('a fix too coarse to answer does not answer', () {
      // The general gate admits 150 m fixes. Against a 30 m boundary that is
      // noise, and reading it as "they have crossed" would announce the far
      // platform to a rider still on the near one.
      final ride = arrivedAtDadarCentral();

      final coarse = ride.onFix(lat: 19.01826, lng: 72.84234, accuracyM: 120);

      expect(coarse, isEmpty);
      expect(ride.reachedIndex, 2);
    });

    test('the rails do not describe the track two kilometres away', () {
      // Extended up the corridor the line stops being the rails: the real
      // alignment curves and a straight line does not, which put the
      // approaching train 148 m on the wrong side near Sion. So the question
      // is only asked within range of the pair.
      final ride = arrivedAtDadarCentral();

      // A fix out at Sion, well past the range bound.
      final farAway = ride.onFix(
        lat: 19.0465213,
        lng: 72.8632834,
        accuracyM: 14,
      );

      expect(farAway.map((a) => a.stationId), isNot(contains('dadar_western')));
    });

    test('a pair with no rails curated keeps the older behaviour', () {
      // Parel to Prabhadevi has no line yet, and must not go silent because of
      // it: the far half follows the near one straight away, as every pair did
      // before today.
      final ride = _dadarRide(); // same chain, no walkCrossings
      ride.onFix(lat: 19.02999, lng: 72.85197, accuracyM: 14);
      ride.onFix(lat: 19.02292, lng: 72.84690, accuracyM: 76);
      ride.onFix(lat: 19.02005, lng: 72.84518, accuracyM: 20);

      final next = ride.onFix(lat: 19.01704, lng: 72.84283, accuracyM: 20);

      expect(ride.reachedIndex, greaterThanOrEqualTo(2));
      expect(next.map((a) => a.stationId), isNot(contains('prabhadevi')));
    });

    test('the rails serve both directions from one line', () {
      // Coming up the Western line the far half is Dadar Central, on the OTHER
      // side of the same rails. Which side means "across" is taken from the
      // station nodes, so the curated line never has to say.
      final ride = RideProgress(
        chain: _dadarReturnChain,
        destinationStationId: 'matunga',
        approachRadiusM: const {'dadar_western': 1200, 'matunga': 1000},
        arrivalAnnouncements: const {
          'dadar_western': 'You have reached Dadar Western. Walk across.',
          'dadar': 'You are at Dadar Central. Take the Central train.',
        },
        walkInterchangeStationIds: const {'dadar_western'},
        walkCrossings: const {'dadar_western': _dadarRails},
      );
      ride.onFix(lat: 19.0074717, lng: 72.8358965, accuracyM: 20); // Prabhadevi
      // Reaching Dadar Western itself.
      ride.onFix(lat: 19.01826, lng: 72.84234, accuracyM: 14);
      expect(ride.reachedIndex, 2);

      // Now on the Central platform, 31 m the other side of the rails.
      final across = ride.onFix(lat: 19.01704, lng: 72.84283, accuracyM: 20);

      expect(across.single.stationId, 'dadar');
      expect(ride.reachedIndex, 3);
    });

    test('THE EMPTY BAND IS IN ONE PLACE, whichever way the rider walks', () {
      // 29 Dec 2026. The 28 Aug ride put Central fixes at +1 m and below and
      // Western ones at +58 and above, so the boundary is +30, on the WESTERN
      // side of the rails. It was mirrored to -30 for a rider walking the
      // other way, inside the Central cluster, so somebody standing between
      // -30 and +1 on the Central platform was never told to take the train.
      RideProgress atWestern() {
        final ride = RideProgress(
          chain: _dadarReturnChain,
          destinationStationId: 'matunga',
          walkInterchangeStationIds: const {'dadar_western'},
          walkCrossings: const {'dadar_western': _dadarRails},
        );
        ride.onFix(lat: 19.0074717, lng: 72.8358965, accuracyM: 20);
        ride.onFix(lat: 19.01826, lng: 72.84234, accuracyM: 14);
        expect(ride.reachedIndex, 2);
        return ride;
      }

      // +8 m: Central, and well short of the band.
      final onCentral = atWestern().onFix(
        lat: 19.018298,
        lng: 72.843318,
        accuracyM: 14,
      );
      expect(onCentral.map((a) => a.stationId), contains('dadar'));

      // +66 m: near the closest a Western fix ever came to the rails.
      final stillWestern = atWestern().onFix(
        lat: 19.018648,
        lng: 72.842907,
        accuracyM: 14,
      );
      expect(stillWestern.map((a) => a.stationId), isNot(contains('dadar')));
    });
  });

  group('THE 5 SEP 2026 FALSE PASS AT KURLA', () {
    // A tester's Xiaomi, riding Ghatkopar toward Chembur with a change at
    // Kurla, announced "You have passed Kurla" AND "You have passed Tilak
    // Nagar" in the same second, from a fix that was 1510 m SHORT of Kurla and
    // closing at 25 m/s. Both fixes below are real, lifted from the log.
    //
    // Nothing about the fix was poor: 10 m accuracy, steady speed, positions
    // monotonic, and it sat 7 m from the Vidyavihar to Kurla leg it was
    // actually travelling. The geometry did it. The Kurla to Tilak Nagar leg
    // runs almost due east, so its northward component is tiny, and a fix
    // 911 m north of it produced a positive dot product against that sliver.
    //
    // The cost was not cosmetic. Passing Kurla marks the interchange done, and
    // the rider had a wake ladder up for that very change.
    test('a fix short of the interchange passes NEITHER station', () {
      final ride = _kurlaRide();

      // Localised at Vidyavihar, 15:31:40 in the log, which is the last
      // honest thing the ride knew.
      ride.onFix(lat: 19.08001, lng: 72.89830, accuracyM: 31);
      expect(ride.reachedIndex, 1, reason: 'the fixture starts at Vidyavihar');

      // 15:32:26. 1510 m from Kurla, 911 m from Tilak Nagar, both fences
      // untouched, and the train is still approaching Kurla.
      final spoken = ride.onFix(lat: 19.07398, lng: 72.89041, accuracyM: 10);

      expect(
        spoken.map((a) => a.stationId),
        isNot(contains('kurla')),
        reason: 'the train was 1510 m short of Kurla and closing',
      );
      expect(
        spoken.map((a) => a.stationId),
        isNot(contains('tilak_nagar')),
        reason: 'and it was never on the line Tilak Nagar sits on',
      );
      expect(
        ride.reachedIndex,
        1,
        reason: 'the ride has got no further than Vidyavihar',
      );
    });

    test(
      'and the interchange is still announced when it is really reached',
      () {
        // The other half, or the fix would be a mute button. Same ride, carried
        // on to Kurla's own fence.
        final ride = _kurlaRide();
        ride.onFix(lat: 19.08001, lng: 72.89830, accuracyM: 31);
        ride.onFix(lat: 19.07398, lng: 72.89041, accuracyM: 10);

        final spoken = ride.onFix(
          lat: 19.0652797,
          lng: 72.8793805,
          accuracyM: 15,
        );

        expect(spoken.map((a) => a.stationId), contains('kurla'));
        expect(ride.reachedIndex, 2);
      },
    );
  });
}
