const assert = require("node:assert/strict");
const test = require("node:test");
const { generateDiarySummary } = require("./index");
const { parseDiaryRequest, generateDiaryDraft } = require("./generate-diary-draft");

const now = Date.parse("2026-11-30T00:00:00Z");
const request = {
  date: "2026-11-29",
  dayStart: "2026-11-28T18:30:00Z",
  dayEnd: "2026-11-29T18:30:00Z",
  events: [{ time: "13:00", text: "Visited a museum", latitude: 12 }],
  newsTopics: ['space', '"climate"', 'space'],
};

test("validates a completed local day and sends only supported fields", () => {
  const input = parseDiaryRequest(request, now);
  assert.deepEqual(input.events, [{ time: "13:00", text: "Visited a museum" }]);
  assert.deepEqual(input.newsTopics, ["space", "climate"]);
  assert.equal(parseDiaryRequest(request, Date.parse(request.dayStart)), null);
  assert.equal(parseDiaryRequest({ ...request, events: [{ time: "13:00" }] }, now), null);
});

test("allows a manual draft for today and limits the news window to now", () => {
  const afternoon = Date.parse("2026-11-29T07:30:00Z");
  assert.equal(parseDiaryRequest(request, afternoon), null);
  const manual = { ...request, manual: true };
  assert.equal(parseDiaryRequest(manual, afternoon).end, afternoon);
  assert.equal(parseDiaryRequest(manual, Date.parse(request.dayStart) - 1), null);
});

test("keeps tracking markers out of the diary prompt for old and new clients", async () => {
  const input = parseDiaryRequest({
    ...request,
    newsTopics: [],
    events: [
      { time: "09:00", text: "Recording your diary for today", location: "Paris", weather: "Cloudy" },
      { time: "10:00", text: "Hourly check-in" },
      { time: "12:00", text: "Periodic sample", eventType: "hourly_checkin" },
      { time: "15:00", text: "Visited the museum", eventType: "arrival" },
    ],
  }, now);
  await generateDiaryDraft(input, async (_, fields) => {
    assert.deepEqual(fields, {
      date: request.date,
      events: [{ time: "15:00", text: "Visited the museum" }],
      context: { location: "Paris", weather: "Cloudy" },
    });
    return { title: "Museum afternoon", summary: "I spent the afternoon at the museum." };
  });
});

test("keeps useful context on a day with only background readings", () => {
  const input = parseDiaryRequest({
    ...request,
    events: [{ time: "09:00", text: "Started tracking today.", location: "Pisa", weather: "Sunny" }],
  }, now);
  assert.deepEqual(input.events, []);
  assert.deepEqual(input.context, { location: "Pisa", weather: "Sunny" });
});

test("passes meaningful weather changes to the diary without exact readings", async () => {
  const input = parseDiaryRequest({
    ...request,
    newsTopics: [],
    events: [
      { time: "08:00", eventType: "day_baseline", weather: "Partly cloudy, 24°C" },
      { time: "09:00", eventType: "weather", text: "Weather changed from 24°C to 25°C", weather: "Partly cloudy, 25°C" },
      { time: "10:00", eventType: "weather", text: "Weather changed from 25°C to 24°C", weather: "Rain, 24°C" },
      { time: "13:00", eventType: "arrival", text: "Visited the museum", weather: "Rain, 23°C" },
      { time: "14:00", eventType: "weather", text: "Weather changed from 23°C to 21°C", weather: "Rain, 21°C" },
      { time: "15:00", eventType: "weather", text: "Weather changed from 21°C to 20°C", weather: "Rain, 20°C" },
    ],
  }, now);
  await generateDiaryDraft(input, async (instructions, fields) => {
    assert.match(instructions, /avoid exact temperatures/);
    assert.deepEqual(fields.events, [{ time: "13:00", text: "Visited the museum", weather: "Rain" }]);
    assert.deepEqual(fields.context, { location: undefined, weather: "Partly cloudy" });
    assert.deepEqual(fields.weatherChanges, [
      { time: "10:00", from: "Partly cloudy", to: "Rain" },
      { time: "15:00", temperatureTrend: "cooler" },
    ]);
    assert.doesNotMatch(JSON.stringify(fields), /°[CF]|Hourly check-in|Weather changed from/);
    return { title: "A rainy afternoon", summary: "It started raining by late morning and cooled down later." };
  });
});

test("handles older weather-only entries without timeline event types", () => {
  const input = parseDiaryRequest({
    ...request,
    events: [{ time: "16:00", text: "Weather changed from 21°C to 26°C" }],
  }, now);
  assert.deepEqual(input.events, []);
  assert.deepEqual(input.weatherChanges, [{ time: "16:00", temperatureTrend: "warmer" }]);
});

test("joins the drafted paragraphs with blank lines", async () => {
  const input = parseDiaryRequest({ ...request, newsTopics: [] }, now);
  const draft = await generateDiaryDraft(input, async () => ({
    title: "Museum day",
    paragraphs: ["I went to the museum.", " ", "Later I went home. "],
  }));
  assert.equal(draft.summary, "I went to the museum.\n\nLater I went home.");
});

test("says what each place is once, with its first visit", async () => {
  const input = parseDiaryRequest({
    ...request,
    newsTopics: [],
    events: [
      { text: "Arrived at Toit", location: "Toit", about: "Brewpub with craft beers", eventType: "arrival" },
      { text: "Still at Toit", location: "Toit", about: "Brewpub with craft beers", eventType: "note" },
      { text: "Walked around", about: "Neighbourhood", eventType: "note" },
    ],
  }, now);
  await generateDiaryDraft(input, async (instructions, fields) => {
    assert.match(instructions, /'about'/);
    assert.deepEqual(fields.events, [
      { text: "Arrived at Toit", location: "Toit", about: "Brewpub with craft beers" },
      { text: "Still at Toit", location: "Toit" },
      { text: "Walked around" },
    ]);
    return { title: "Toit", summary: "I went to Toit, a busy brewpub." };
  });
});

test("passes detected trip modes while omitting uncertain ones", async () => {
  const input = parseDiaryRequest({
    ...request,
    newsTopics: [],
    events: [
      { text: "Arrived at the museum", eventType: "arrival", transportMode: "cycling" },
      { text: "Arrived at the park", eventType: "arrival", transportMode: "moved" },
    ],
  }, now);
  await generateDiaryDraft(input, async (_, fields) => {
    assert.deepEqual(fields.events, [
      { text: "Arrived at the museum", transportMode: "cycling" },
      { text: "Arrived at the park" },
    ]);
    return { title: "Out and about", summary: "I cycled to the museum and went to the park later." };
  });
});

test("drafts a title and summary plus a separate news snippet with source links", async () => {
  const input = parseDiaryRequest(request, now);
  const generate = async (_, fields) => {
    if (fields.events) {
      assert.deepEqual(Object.keys(fields), ["date", "events"]);
      return { title: "Museum afternoon", summary: "I visited a museum in the afternoon." };
    }
    assert.deepEqual(Object.keys(fields), ["topics", "headlines"]);
    return { snippet: "A new telescope has opened.", selected: [0, 0, 100] };
  };
  const findNews = async (fields) => {
    assert.deepEqual(Object.keys(fields), ["newsTopics", "start", "end"]);
    return [{ title: "A new telescope opens", url: "https://example.com/telescope" }];
  };
  assert.deepEqual(await generateDiaryDraft(input, generate, findNews), {
    title: "Museum afternoon",
    summary: "I visited a museum in the afternoon.\n\nNews highlights\nA new telescope has opened.\n\nhttps://example.com/telescope",
  });
});

test("omits unsourced news rather than saving an invented article", async () => {
  const draft = { title: "Museum afternoon", summary: "I visited a museum." };
  assert.deepEqual(await generateDiaryDraft(
    parseDiaryRequest(request, now),
    async (_, fields) => fields.events ? draft : { snippet: "Unsourced news", selected: [99] },
    async () => [{ title: "A new telescope opens", url: "https://example.com/telescope" }],
  ), draft);
});

test("still saves a useful draft when the news index fails", async () => {
  const draft = { title: "Museum afternoon", summary: "I visited a museum." };
  assert.deepEqual(await generateDiaryDraft(
    parseDiaryRequest(request, now),
    async () => draft,
    async () => { throw new Error("News offline"); },
  ), draft);
});

test("rejects unsigned or invalid requests before calling paid services", async () => {
  await assert.rejects(generateDiarySummary.run({ data: request }), { code: "unauthenticated" });
  await assert.rejects(generateDiarySummary.run({ auth: { uid: "test-user" }, data: {} }), {
    code: "invalid-argument",
  });
});
