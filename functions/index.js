const { initializeApp } = require("firebase-admin/app");
const { getFirestore, FieldValue } = require("firebase-admin/firestore");
const { onCall, HttpsError } = require("firebase-functions/v2/https");
const logger = require("firebase-functions/logger");

const { parseDiaryRequest, generateDiaryDraft } = require("./generate-diary-draft");

initializeApp();
const db = getFirestore();

const DEFAULT_USER_DAILY_LIMIT = 3;
const DEFAULT_GLOBAL_DAILY_LIMIT = 100;
const QUOTA_CONFIG_TTL_MS = 5 * 60 * 1000;

let cachedQuotaConfig = null;
let cachedQuotaConfigAt = 0;

async function getQuotaLimits() {
    const now = Date.now();
    if (cachedQuotaConfig && now - cachedQuotaConfigAt < QUOTA_CONFIG_TTL_MS) {
        return cachedQuotaConfig;
    }

    let userDailyLimit = DEFAULT_USER_DAILY_LIMIT;
    let globalDailyLimit = DEFAULT_GLOBAL_DAILY_LIMIT;

    try {
        const snap = await db.doc("app_config/ai_quota").get();
        if (snap.exists) {
            const data = snap.data() || {};
            if (Number.isInteger(data.userDailyLimit) && data.userDailyLimit > 0) {
                userDailyLimit = data.userDailyLimit;
            }
            if (Number.isInteger(data.globalDailyLimit) && data.globalDailyLimit > 0) {
                globalDailyLimit = data.globalDailyLimit;
            }
        }
    } catch (err) {
        logger.warn("Could not read app_config/ai_quota; using defaults", {
            error: err.message,
        });
    }

    cachedQuotaConfig = { userDailyLimit, globalDailyLimit };
    cachedQuotaConfigAt = now;
    return cachedQuotaConfig;
}

function utcDayKey() {
    return new Date().toISOString().slice(0, 10);
}

async function reserveQuotaSlot(uid) {
    const { userDailyLimit, globalDailyLimit } = await getQuotaLimits();
    const dayKey = utcDayKey();
    const globalRef = db.doc(`ai_quotas/${dayKey}`);
    const userRef = db.doc(`ai_quotas/${dayKey}/users/${uid}`);

    await db.runTransaction(async (tx) => {
        const [globalSnap, userSnap] = await Promise.all([
            tx.get(globalRef),
            tx.get(userRef),
        ]);

        const globalCount = globalSnap.exists ? (globalSnap.data().count || 0) : 0;
        const userCount = userSnap.exists ? (userSnap.data().count || 0) : 0;

        if (userCount >= userDailyLimit) {
            throw new HttpsError(
                "resource-exhausted",
                "You have reached today's AI diary generation limit.",
            );
        }

        if (globalCount >= globalDailyLimit) {
            throw new HttpsError(
                "resource-exhausted",
                "The AI diary service has reached its daily capacity. Please try again tomorrow.",
            );
        }

        tx.set(
            globalRef,
            { count: globalCount + 1, updatedAt: FieldValue.serverTimestamp() },
            { merge: true },
        );
        tx.set(
            userRef,
            { count: userCount + 1, updatedAt: FieldValue.serverTimestamp() },
            { merge: true },
        );
    });

    return { dayKey };
}

async function refundQuotaSlot(uid, dayKey) {
    try {
        const globalRef = db.doc(`ai_quotas/${dayKey}`);
        const userRef = db.doc(`ai_quotas/${dayKey}/users/${uid}`);
        await db.runTransaction(async (tx) => {
            const [globalSnap, userSnap] = await Promise.all([
                tx.get(globalRef),
                tx.get(userRef),
            ]);
            const globalCount = globalSnap.exists ? (globalSnap.data().count || 0) : 0;
            const userCount = userSnap.exists ? (userSnap.data().count || 0) : 0;

            if (globalCount > 0) {
                tx.update(globalRef, { count: globalCount - 1 });
            }
            if (userCount > 0) {
                tx.update(userRef, { count: userCount - 1 });
            }
        });
    } catch (err) {
        logger.warn("Quota refund failed", { error: err.message });
    }
}

exports.generateDiarySummary = onCall(
    {
        region: "asia-south1",
        timeoutSeconds: 60,
        memory: "256MiB",
        maxInstances: 10,
    },
    async (request) => {
        const uid = request.auth?.uid;
        if (!uid) {
            throw new HttpsError(
                "unauthenticated",
                "You must be signed in to generate a diary entry.",
            );
        }

        const parsed = parseDiaryRequest(request.data);
        if (!parsed) {
            throw new HttpsError(
                "invalid-argument",
                "Add a note, tag, moment, or tracked place before generating a diary.",
            );
        }

        const { dayKey } = await reserveQuotaSlot(uid);

        try {
            const result = await generateDiaryDraft(parsed);
            logger.info("Diary draft generated", {
                manual: parsed.manual,
                hasNote: Boolean(parsed.personalNote),
                locationCount: parsed.locations?.length ?? 0,
                momentCount: parsed.moments?.length ?? 0,
            });
            return result;
        } catch (err) {
            await refundQuotaSlot(uid, dayKey);
            if (err instanceof HttpsError) throw err;

            logger.error("Diary generation failed", {
                name: err?.name,
                message: err?.message,
            });
            throw new HttpsError(
                "unavailable",
                "Could not generate your diary right now. Please try again.",
            );
        }
    },
);