const assert = require("node:assert/strict");
const test = require("node:test");
const { findTransitStops, parsePoints, stopAt } = require("./transit-stops");

const point = { latitude: 13.1986, longitude: 77.7066 };

function place(metresNorth, types, primaryType = types[0]) {
  return {
    primaryType,
    types,
    location: { latitude: point.latitude + metresNorth / 111195, longitude: point.longitude },
  };
}

test("an airport counts within 3 km, a station only within 400 m", () => {
  assert.equal(stopAt(point, [place(2500, ["airport"])]), "airport");
  assert.equal(stopAt(point, [place(350, ["train_station", "transit_station"])]), "station");
  assert.equal(stopAt(point, [place(900, ["train_station"])]), null);
  assert.equal(stopAt(point, [place(4000, ["airport"])]), null);
  assert.equal(stopAt(point, []), null);
});

test("a business that only lists airport among its types is not an airport", () => {
  assert.equal(stopAt(point, [place(500, ["travel_agency", "airport"])]), null);
  assert.equal(
    stopAt(point, [place(500, ["taxi_stand", "airport"]), place(200, ["train_station"])]),
    "station");
});

test("an airport beats a nearer station", () => {
  assert.equal(stopAt(point, [place(100, ["train_station"]), place(1500, ["airport"])]), "airport");
});

test("accepts 1 to 6 valid points only", () => {
  assert.deepEqual(parsePoints({ points: [point] }), [point]);
  assert.equal(parsePoints({ points: [] }), null);
  assert.equal(parsePoints({ points: Array(7).fill(point) }), null);
  assert.equal(parsePoints({ points: [{ latitude: 95, longitude: 0 }] }), null);
  assert.equal(parsePoints({}), null);
});

test("asks Google once per point and keeps the order", async () => {
  const replies = [[place(200, ["airport"])], [], [place(100, ["train_station"])]];
  let calls = 0;
  const stops = await findTransitStops({
    points: [point, point, point],
    key: "test",
    request: async (_url, options) => {
      assert.match(options.headers["X-Goog-FieldMask"], /places.types/);
      return { ok: true, json: async () => ({ places: replies[calls++] }) };
    },
  });
  assert.deepEqual(stops, ["airport", null, "station"]);
});
