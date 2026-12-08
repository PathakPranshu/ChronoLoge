const assert = require("node:assert/strict");
const test = require("node:test");
const {
  autocompleteBody,
  cleanQuery,
  placeLocation,
  readSuggestions,
  searchPlaces,
} = require("./place-search");

const bengaluru = { latitude: 12.97, longitude: 77.59 };

test("cleans the search text", () => {
  assert.equal(cleanQuery("  Cubbon Park "), "Cubbon Park");
  assert.equal(cleanQuery("x"), null);
  assert.equal(cleanQuery(undefined), null);
});

test("biases the search around the user only when their location is known", () => {
  assert.deepEqual(autocompleteBody("home", bengaluru).locationBias.circle.center, bengaluru);
  assert.equal(autocompleteBody("home", {}).locationBias, undefined);
});

test("keeps place suggestions with a title and a valid ID", () => {
  const suggestions = readSuggestions({
    suggestions: [
      {
        placePrediction: {
          placeId: "abc",
          structuredFormat: {
            mainText: { text: "Christ University" },
            secondaryText: { text: "Hosur Road, Bengaluru" },
          },
        },
      },
      { queryPrediction: { text: { text: "christ university hostel" } } },
      { placePrediction: { placeId: "bad id!", text: { text: "Broken" } } },
    ],
  });
  assert.deepEqual(suggestions, [
    { placeId: "abc", title: "Christ University", subtitle: "Hosur Road, Bengaluru" },
  ]);
});

test("searches with Autocomplete and reads the place's location cheaply", async () => {
  const calls = [];
  const request = async (url, options) => {
    calls.push({ url, options });
    return {
      ok: true,
      json: async () => url.endsWith(":autocomplete")
        ? { suggestions: [{ placePrediction: { placeId: "abc", text: { text: "Office" } } }] }
        : {
          location: { latitude: 12.93, longitude: 77.6 },
          formattedAddress: "Koramangala, Bengaluru",
        },
    };
  };

  const found = await searchPlaces({ query: "office", near: bengaluru, key: "k", request });
  assert.equal(found[0].title, "Office");
  assert.equal(JSON.parse(calls[0].options.body).input, "office");

  const place = await placeLocation({ placeId: "abc", key: "k", request });
  assert.deepEqual(place, {
    latitude: 12.93,
    longitude: 77.6,
    address: "Koramangala, Bengaluru",
  });
  // Location and address only: billed as Place Details Essentials.
  assert.equal(calls[1].options.headers["X-Goog-FieldMask"], "id,location,formattedAddress");
});

test("reports a failed search", async () => {
  await assert.rejects(searchPlaces({
    query: "office",
    near: bengaluru,
    key: "k",
    request: async () => ({ ok: false, status: 500 }),
  }));
});
