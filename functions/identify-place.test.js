const assert = require("node:assert/strict");
const test = require("node:test");
const {
  identifyPlace,
  isUsableNamingFix,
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

test("prefers the well-known place when several are equally close", () => {
  const match = matchNamedPlace(fix, [
    place("Legislators' Canteen", 20, "restaurant", 40),
    place("Vidhana Soudha", 25, "government_office", 40000),
  ]);
  assert.equal(match.name, "Vidhana Soudha");
});

test("gives up when equally close places are equally known", () => {
  assert.equal(matchNamedPlace(fix, [
    place("Cafe A", 10, "cafe", 300),
    place("Cafe B", 14, "cafe", 250),
  ]), null);
});

test("skips places without a name", () => {
  assert.equal(matchNamedPlace(fix, [place("", 5, "cafe")]), null);
});

test("accepts fixes up to 75 m and rejects worse ones", () => {
  assert.equal(isUsableNamingFix({ ...fix, accuracyMetres: 75 }), true);
  assert.equal(isUsableNamingFix({ ...fix, accuracyMetres: 76 }), false);
  assert.equal(isUsableNamingFix({ latitude: 91, longitude: 0, accuracyMetres: 5 }), false);
});

test("searches all place types near the fix, nearest first", () => {
  const body = namingSearchBody(fix);
  assert.equal(body.rankPreference, "DISTANCE");
  assert.equal(body.includedPrimaryTypes, undefined);
  assert.ok(body.excludedPrimaryTypes.includes("atm"));
  assert.equal(body.locationRestriction.circle.radius, 150);
});

test("asks Places for names only and returns the match", async () => {
  let sent;
  const match = await identifyPlace({
    fix,
    key: "test-key",
    request: async (url, options) => {
      sent = { url, options };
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
});

test("reports a failed Places request", async () => {
  await assert.rejects(identifyPlace({
    fix,
    key: "test-key",
    request: async () => ({ ok: false, status: 403 }),
  }));
});
