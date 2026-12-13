const assert = require("node:assert/strict");
const test = require("node:test");
const {
  airportSearchBody,
  identifyPlace,
  isUsableNamingFix,
  matchAirport,
  matchNamedPlace,
  namingSearchBody,
} = require("./identify-place");

const fix = { latitude: 12.9791, longitude: 77.5913, accuracyMetres: 10 };

function place(name, metresNorth, primaryType, userRatingCount = 0) {
  return {
    displayName: { text: name },
    primaryType,
    primaryTypeDisplayName: { text: primaryType.replaceAll("_", " ") },
    userRatingCount,
    location: { latitude: fix.latitude + metresNorth / 111195, longitude: fix.longitude },
  };
}

test("names a café the user is standing at", () => {
  const match = matchNamedPlace(fix, [
    place("Third Wave Coffee", 8, "cafe"),
    place("Some Bank", 60, "bank"),
  ]);
  assert.equal(match.name, "Third Wave Coffee");
  assert.equal(match.primaryType, "cafe");
  assert.equal(match.typeLabel, "cafe");
  assert.equal(match.summary, null);
  assert.equal(match.large, false);
});

test("names a large government building whose pin is far from the user", () => {
  const building = place("Vidhana Soudha", 110, "government_office", 40000);
  building.editorialSummary = { text: "Seat of the state legislature." };
  const match = matchNamedPlace(fix, [building]);
  assert.equal(match.name, "Vidhana Soudha");
  assert.equal(match.large, true);
  assert.equal(match.summary, "Seat of the state legislature.");
});

test("ignores a small shop whose pin is too far away", () => {
  assert.equal(matchNamedPlace(fix, [place("Corner Store", 90, "store")]), null);
});

test("a landmark further away beats a small place right next to the user", () => {
  const match = matchNamedPlace(fix, [
    place("Tea Stall", 5, "cafe", 12),
    place("Birla Museum", 120, "museum", 8000),
  ]);
  assert.equal(match.name, "Birla Museum");
});

test("a helipad or desk filed under airport is not named", () => {
  assert.equal(matchNamedPlace(fix, [place("Pilani helipad", 30, "airport", 15)]), null);
  const match = matchNamedPlace(fix, [
    place("Pilani helipad", 30, "airport", 15),
    place("BITS Pilani", 140, "university", 6000),
  ]);
  assert.equal(match.name, "BITS Pilani");
});

test("prefers the well-known place when several are equally close", () => {
  const match = matchNamedPlace(fix, [
    place("Legislators' Canteen", 20, "restaurant", 40),
    place("Vidhana Soudha", 25, "government_office", 40000),
  ]);
  assert.equal(match.name, "Vidhana Soudha");
});

test("the more reviewed of two cafés wins, the nearer one on a tie", () => {
  assert.equal(matchNamedPlace(fix, [
    place("Cafe A", 14, "cafe", 250),
    place("Cafe B", 10, "cafe", 300),
  ]).name, "Cafe B");
  assert.equal(matchNamedPlace(fix, [
    place("Cafe A", 14, "cafe", 300),
    place("Cafe B", 10, "cafe", 300),
  ]).name, "Cafe B");
});

test("skips places without a name", () => {
  assert.equal(matchNamedPlace(fix, [place("", 5, "cafe")]), null);
});

test("accepts fixes up to 75 m and rejects worse ones", () => {
  assert.equal(isUsableNamingFix({ ...fix, accuracyMetres: 75 }), true);
  assert.equal(isUsableNamingFix({ ...fix, accuracyMetres: 76 }), false);
  assert.equal(isUsableNamingFix({ latitude: 91, longitude: 0, accuracyMetres: 5 }), false);
});

test("searches all place types near the fix, best known first", () => {
  const body = namingSearchBody(fix);
  assert.equal(body.rankPreference, "POPULARITY");
  assert.equal(body.includedPrimaryTypes, undefined);
  assert.ok(body.excludedPrimaryTypes.includes("atm"));
  assert.equal(body.locationRestriction.circle.radius, 150);
});

test("asks Places for names only and returns the match", async () => {
  let sent;
  let calls = 0;
  const match = await identifyPlace({
    fix,
    key: "test-key",
    request: async (url, options) => {
      sent = { url, options };
      calls++;
      return {
        ok: true,
        json: async () => ({ places: [place("Cubbon Park", 30, "park", 90000)] }),
      };
    },
  });
  assert.equal(match.name, "Cubbon Park");
  assert.equal(sent.url, "https://places.googleapis.com/v1/places:searchNearby");
  assert.match(sent.options.headers["X-Goog-FieldMask"], /places\.displayName/);
  assert.doesNotMatch(sent.options.headers["X-Goog-FieldMask"], /photos/);
  assert.equal(calls, 1, "no airport search when the stop is already named");
});

test("names the airport at a terminal far from the airport's pin", () => {
  const airport = place("Kempegowda International Airport", 1600, "airport", 90000);
  const match = matchAirport(fix, [place("Airport Taxi Stand", 50, "taxi_stand"), airport]);
  assert.equal(match.name, "Kempegowda International Airport");
  assert.equal(match.primaryType, "airport");
  assert.equal(match.large, true);
});

test("the airport itself beats a desk inside it typed as airport", () => {
  const match = matchAirport(fix, [
    place("Information Desk", 20, "airport", 40),
    place("Kempegowda International Airport", 1600, "international_airport", 120000),
  ]);
  assert.equal(match.name, "Kempegowda International Airport");
  assert.equal(match.large, true);
});

test("a desk named as an airport is swapped for the airport", async () => {
  const match = await identifyPlace({
    fix,
    key: "test-key",
    request: async (_url, options) => {
      const body = JSON.parse(options.body);
      const places = body.includedPrimaryTypes?.includes("airport")
        ? [place("Information Desk", 20, "airport", 40),
          place("Kempegowda International Airport", 1600, "airport", 120000)]
        : [place("Information Desk", 20, "airport", 40)];
      return { ok: true, json: async () => ({ places }) };
    },
  });
  assert.equal(match.name, "Kempegowda International Airport");
});

test("a business filed under airport is not named as one", async () => {
  const match = await identifyPlace({
    fix,
    key: "test-key",
    request: async (_url, options) => {
      const body = JSON.parse(options.body);
      const places = body.includedPrimaryTypes?.includes("airport")
        ? [place("La Conciergerie Paris Airport", 900, "airport", 60)]
        : [];
      return { ok: true, json: async () => ({ places }) };
    },
  });
  assert.equal(match, null);
});

test("an airport more than 3 km away is not where the user is", () => {
  assert.equal(matchAirport(fix, [place("Far Airport", 3500, "airport", 9000)]), null);
});

test("searches only for airports within 3 km", () => {
  const body = airportSearchBody(fix);
  assert.deepEqual(body.includedPrimaryTypes, ["airport", "international_airport"]);
  assert.equal(body.rankPreference, "POPULARITY");
  assert.equal(body.locationRestriction.circle.radius, 3000);
});

test("looks for an airport only when nothing nearer is named", async () => {
  const bodies = [];
  const match = await identifyPlace({
    fix,
    key: "test-key",
    request: async (_url, options) => {
      const body = JSON.parse(options.body);
      bodies.push(body);
      const places = body.includedPrimaryTypes?.includes("airport")
        ? [place("Chennai International Airport", 1600, "airport", 90000)]
        : [];
      return { ok: true, json: async () => ({ places }) };
    },
  });
  assert.equal(match.name, "Chennai International Airport");
  assert.equal(bodies.length, 2);
});

test("reports a failed Places request", async () => {
  await assert.rejects(identifyPlace({
    fix,
    key: "test-key",
    request: async () => ({ ok: false, status: 403 }),
  }));
});
