const { createHash } = require("node:crypto");
const { initializeApp } = require("firebase-admin/app");
const { getStorage } = require("firebase-admin/storage");
const { defineSecret } = require("firebase-functions/params");
const { HttpsError, onCall } = require("firebase-functions/v2/https");
const {
  isUsableFix,
  matchReviewedVenue,
  nearbySearchBody,
  venueTypes,
} = require("./match-reviewed-venue");
const {
  cleanPlaceName,
  hasLocation,
  isPlaceId,
  loadPlacePhoto,
} = require("./place-photo");
const { identifyPlace, isUsableNamingFix } = require("./identify-place");
const { cleanQuery, placeLocation, searchPlaces } = require("./place-search");
const { findTransitStops, parsePoints } = require("./transit-stops");
const { parseDiaryRequest, generateDiaryDraft } = require("./generate-diary-draft");

initializeApp();
const placesKey = defineSecret("GOOGLE_PLACES_API_KEY");
const maxLookupsPerDay = 25;
const maxLookupsPerUserPerDay = 5;

// Reserve a lookup before calling Google. A generation check keeps the limit
// shared across all function instances and concurrent requests.
async function reserveRequest(uid, counterName, totalLimit, userLimit) {
  const day = new Date().toISOString().slice(0, 10);
  const file = getStorage().bucket().file(`server/${counterName}/${day}.json`);
  const userKey = createHash("sha256").update(uid).digest("hex");
  for (let attempt = 0; attempt < 5; attempt++) {
    let generation = 0;
    let counter = { total: 0, users: {} };
    try {
      const [metadata] = await file.getMetadata();
      generation = metadata.generation;
      const [data] = await file.bucket.file(file.name, { generation }).download();
      counter = JSON.parse(data.toString());
    } catch (error) {
      if (Number(error.code) !== 404) throw error;
      if (generation !== 0) continue;
    }

    const userCount = counter.users[userKey] ?? 0;
    if (counter.total >= totalLimit || userCount >= userLimit) {
      return false;
    }
    counter.total++;
    counter.users[userKey] = userCount + 1;
    try {
      await file.save(JSON.stringify(counter), {
        contentType: "application/json",
        resumable: false,
        preconditionOpts: { ifGenerationMatch: generation },
      });
      return true;
    } catch (error) {
      if (Number(error.code) !== 412) throw error;
    }
  }
  return false;
}

exports.lookupReviewedVenue = onCall({
  region: "asia-south1",
  secrets: [placesKey],
  minInstances: 0,
  maxInstances: 2,
  timeoutSeconds: 15,
}, async (request) => {
  if (!request.auth) throw new HttpsError("unauthenticated", "Sign in to look up a venue.");
  const fix = request.data ?? {};
  if (fix.action === "photo") return lookupPlacePhoto(fix);
  if (fix.action === "search" || fix.action === "place") return findSavedPlace(fix);
  if (!isUsableFix(fix)) {
    console.info("Reviewed venue lookup outcome: unusable_fix");
    return { placeId: null };
  }
  if (!await reserveRequest(request.auth.uid, "venue-lookup-quota", maxLookupsPerDay, maxLookupsPerUserPerDay)) {
    throw new HttpsError("resource-exhausted", "Today's venue lookup limit has been reached.");
  }

  try {
    const response = await fetch("https://places.googleapis.com/v1/places:searchNearby", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": placesKey.value(),
        "X-Goog-FieldMask": "places.id,places.location,places.primaryType,places.userRatingCount",
      },
      body: JSON.stringify(nearbySearchBody(fix, venueTypes)),
      signal: AbortSignal.timeout(5000),
    });
    if (!response.ok) {
      console.warn("Places request failed", { status: response.status });
      throw new Error("Places lookup failed");
    }
    const { places = [] } = await response.json();
    const { placeId, outcome, primaryType } = matchReviewedVenue(fix, places);
    console.info(`Reviewed venue lookup outcome: ${outcome}; primary type: ${primaryType ?? "unknown"}`);
    return { placeId };
  } catch (_) {
    // Provider errors may contain request details. Keep them off the client and out of logs.
    throw new HttpsError("unavailable", "Venue lookup is temporarily unavailable.");
  }
});

// Finds a place to save, such as Home or Work: "search" suggests places as the
// user types, "place" returns where the chosen one is.
async function findSavedPlace(data) {
  try {
    if (data.action === "search") {
      const query = cleanQuery(data.query);
      if (!query) return { suggestions: [] };
      return {
        suggestions: await searchPlaces({ query, near: data, key: placesKey.value() }),
      };
    }
    if (!isPlaceId(data.placeId)) {
      throw new HttpsError("invalid-argument", "A place ID is required.");
    }
    return { place: await placeLocation({ placeId: data.placeId, key: placesKey.value() }) };
  } catch (error) {
    if (error instanceof HttpsError) throw error;
    throw new HttpsError("unavailable", "Place search is temporarily unavailable.");
  }
}

// Loads one preview on demand and returns only what is needed to display it.
async function lookupPlacePhoto(data) {
  const placeId = data.placeId;
  const name = cleanPlaceName(data.name);
  const valid = placeId != null
    ? isPlaceId(placeId)
    : isUsableFix(data) || (name != null && hasLocation(data));
  if (!valid) {
    throw new HttpsError("invalid-argument",
      "A place ID, a precise location, or a place name and location is required.");
  }
  // No daily limit on photo previews.

  try {
    const preview = await loadPlacePhoto({
      fix: data,
      placeId,
      name,
      key: placesKey.value(),
    });
    return { photoLookup: true, ...preview };
  } catch (_) {
    throw new HttpsError("unavailable", "Place photos are temporarily unavailable.");
  }
}

// Names the business, building or landmark at a confirmed stop, like Google
// Maps would. Called once per stop, not per location fix.
const maxNamingPerDay = 200;
const maxNamingPerUserPerDay = 30;

exports.identifyPlace = onCall({
  region: "asia-south1",
  secrets: [placesKey],
  minInstances: 0,
  maxInstances: 2,
  timeoutSeconds: 15,
}, async (request) => {
  if (!request.auth) throw new HttpsError("unauthenticated", "Sign in to name a place.");
  const fix = request.data ?? {};
  if (!isUsableNamingFix(fix)) return { place: null };
  if (!await reserveRequest(request.auth.uid, "place-name-quota", maxNamingPerDay, maxNamingPerUserPerDay)) {
    throw new HttpsError("resource-exhausted", "Today's place naming limit has been reached.");
  }
  try {
    const place = await identifyPlace({ fix, key: placesKey.value() });
    console.info(`Place naming outcome: ${place ? "matched" : "no_clear_match"}; ` +
      `primary type: ${place?.primaryType ?? "none"}`);
    return { place };
  } catch (_) {
    // Provider errors may contain request details. Keep them off the client and out of logs.
    throw new HttpsError("unavailable", "Place naming is temporarily unavailable.");
  }
});

// Checks a long trip's start, end and pauses for airports and railway
// stations. Called once per trip of 20 km or more.
exports.findTransitStops = onCall({
  region: "asia-south1",
  // Anyone can reach it, like every callable; the sign-in check is below.
  invoker: "public",
  secrets: [placesKey],
  minInstances: 0,
  maxInstances: 2,
  timeoutSeconds: 20,
}, async (request) => {
  if (!request.auth) throw new HttpsError("unauthenticated", "Sign in to check a trip.");
  const points = parsePoints(request.data);
  if (!points) throw new HttpsError("invalid-argument", "Send 1 to 6 points.");
  if (!await reserveRequest(request.auth.uid, "transit-stop-quota", 100, 10)) {
    throw new HttpsError("resource-exhausted", "Today's trip check limit has been reached.");
  }
  try {
    const { stops, airports } = await findTransitStops({ points, key: placesKey.value() });
    console.info(`Transit stops: ${stops.map((stop) => stop ?? "none").join(", ")}`);
    return { stops, airports };
  } catch (_) {
    throw new HttpsError("unavailable", "Trip checks are temporarily unavailable.");
  }
});

exports.generateDiarySummary = onCall({
  region: "asia-south1",
  minInstances: 0,
  maxInstances: 2,
  timeoutSeconds: 60,
}, async (request) => {
  if (!request.auth) throw new HttpsError("unauthenticated", "Sign in to generate a diary draft.");
  const input = parseDiaryRequest(request.data);
  if (!input) throw new HttpsError("invalid-argument", "Supply a valid diary timeline.");
  try {
    if (!await reserveRequest(request.auth.uid, "diary-summary-quota", 40, 4)) {
      throw new HttpsError("resource-exhausted", "Today's diary draft limit has been reached.");
    }
    return await generateDiaryDraft(input);
  } catch (error) {
    if (error instanceof HttpsError) throw error;
    // Errors and prompts can contain private diary text. Log only a fixed outcome.
    console.warn("Diary draft generation failed");
    throw new HttpsError("unavailable", "Diary drafting is temporarily unavailable.");
  }
});
