const assert = require("node:assert/strict");
const test = require("node:test");
const { airportNameAt, findTransitStops, parsePoints, stopAt } = require("./transit-stops");

const point = { latitude: 13.1986, longitude: 77.7066 };

// Real airports have thousands of reviews.
function place(metresNorth, types, primaryType = types[0], userRatingCount = 20000) {
  return {
    primaryType,
    types,
    userRatingCount,
    location: { latitude: point.latitude + metresNorth / 111195, longitude: point.longitude },
  };
}

test("an airport counts within 3 km, a station only within 400 m", () => {
  assert.equal(stopAt(point, [place(2500, ["airport"])]), "airport");
  assert.equal(stopAt(point, [place(350, ["train_station", "transit_station"])]), "station");
  assert.equal(stopAt(point, [place(900, ["train_station"])]), null);
  assert.equal(stopAt(point, [place(4000, ["airport"])]), null);
  assert.equal(stopAt(point, [place(1600, ["international_airport", "airport"])]), "airport");
  assert.equal(stopAt(point, []), null);
});

test("a business that only lists airport among its types is not an airport", () => {
  assert.equal(stopAt(point, [place(500, ["travel_agency", "airport"])]), null);
  assert.equal(
    stopAt(point, [place(500, ["taxi_stand", "airport"]), place(200, ["train_station"])]),
    "station");
});

test("a shop or desk filed under airport, with few reviews, is not one", () => {
  const concierge = place(800, ["airport"], "airport", 60);
  assert.equal(stopAt(point, [concierge]), null);
  assert.equal(airportNameAt(point, [
    { ...concierge, displayName: { text: "La Conciergerie Paris Airport" } },
  ]), null);
  assert.equal(stopAt(point, [place(800, ["international_airport"], "international_airport", 0)]),
    "airport");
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

test("keeps the order and names airports from a popularity search", async () => {
  const north = (metres) => ({ latitude: point.latitude + metres / 111195, longitude: point.longitude });
  const points = [point, north(50000), north(100000)];
  const replies = new Map([
    [points[0].latitude, [place(200, ["airport"])]],
    [points[1].latitude, []],
    [points[2].latitude, [{ ...place(100, ["train_station"]), location: north(100100) }]],
  ]);
  const popular = [{
    ...place(150, ["airport"]),
    displayName: { text: "Kempegowda International Airport" },
    userRatingCount: 120000,
  }];
  const asked = [];
  const { stops, airports } = await findTransitStops({
    points,
    key: "test",
    request: async (_url, options) => {
      const body = JSON.parse(options.body);
      asked.push(body.rankPreference);
      const places = body.rankPreference === "POPULARITY"
        ? popular
        : replies.get(body.locationRestriction.circle.center.latitude);
      return { ok: true, json: async () => ({ places }) };
    },
  });
  assert.deepEqual(stops, ["airport", null, "station"]);
  assert.deepEqual(airports, ["Kempegowda International Airport", null, null]);
  // Only the airport point needs the second, popularity search.
  assert.equal(asked.filter((rank) => rank === "POPULARITY").length, 1);
});

test("names the airport within 3 km, not a business near it", () => {
  const airport = { ...place(1600, ["airport"]), displayName: { text: "Chennai International Airport" } };
  const agency = { ...place(30, ["travel_agency", "airport"]), displayName: { text: "Speedwings Services" } };
  assert.equal(airportNameAt(point, [agency, airport]), "Chennai International Airport");
  assert.equal(airportNameAt(point, [agency]), null);
  const desk = { ...place(20, ["airport"]), displayName: { text: "Information Desk" }, userRatingCount: 40 };
  const international = {
    ...place(1600, ["international_airport", "airport"]),
    displayName: { text: "Chennai International Airport" },
    userRatingCount: 90000,
  };
  assert.equal(airportNameAt(point, [desk, international]), "Chennai International Airport");
  assert.equal(airportNameAt(point, [{ ...airport, ...place(4000, ["airport"]) }]), null);
});
