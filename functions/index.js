const { createHash } = require("node:crypto");
const { initializeApp } = require("firebase-admin/app");
const { getStorage } = require("firebase-admin/storage");
const { defineSecret } = require("firebase-functions/params");
const { HttpsError, onCall } = require("firebase-functions/v2/https");
const {
  isUsableFix,
  matchReviewedVenue,
  searchRadiusMetres,
  venueTypes,
} = require("./match-reviewed-venue");
const { isPlaceId, loadPlacePhoto } = require("./place-photo");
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
  if (fix.action === "photo") return lookupPlacePhoto(request.auth.uid, fix);
  if (!isUsableFix(fix)) {
    console.info("Reviewed venue lookup outcome: unusable_fix");
    return { placeId: null };
  }
  if (!await reserveRequest(request.auth.uid, "venue-lookup-quota", maxLookupsPerDay, maxLookupsPerUserPerDay)) {
    throw new HttpsError("resource-exhausted", "Today's venue lookup limit has been reached.");
  }

  let response;
  try {
    response = await fetch("https://places.googleapis.com/v1/places:searchNearby", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": placesKey.value(),
        "X-Goog-FieldMask": "places.id,places.location,places.primaryType,places.userRatingCount",
      },
      body: JSON.stringify({
        includedPrimaryTypes: venueTypes,
        rankPreference: "DISTANCE",
        maxResultCount: 10,
        locationRestriction: {
          circle: {
            center: { latitude: fix.latitude, longitude: fix.longitude },
            radius: searchRadiusMetres,
          },
        },
      }),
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

// Loads one preview on demand and returns only what is needed to display it.
async function lookupPlacePhoto(uid, data) {
  const placeId = data.placeId;
  if (placeId != null ? !isPlaceId(placeId) : !isUsableFix(data)) {
    throw new HttpsError("invalid-argument", "A place ID or a precise location is required.");
  }
  if (!await reserveRequest(uid, "place-photo-quota", 25, 10)) {
    throw new HttpsError("resource-exhausted", "Today's place photo limit has been reached.");
  }

  try {
    const preview = await loadPlacePhoto({ fix: data, placeId, key: placesKey.value() });
    return { photoLookup: true, ...preview };
  } catch (_) {
    throw new HttpsError("unavailable", "Place photos are temporarily unavailable.");
  }
}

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
