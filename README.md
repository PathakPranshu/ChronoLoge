# ChronoLoge

ChronoLoge is a Flutter diary prototype that combines manual entries with an
automatic timeline built from location and weather context.

## Current features

- Today timeline and manual diary editing
- Calendar and list views for previous entries
- Image and voice-memo attachments with local file encryption
- SQLCipher-encrypted SQLite storage
- Background location, place, trip, and weather collection
- Firebase email/password and Google authentication
- Light/dark themes, accent colors, units, and news interests

## Structure

The app uses feature-based MVVM folders under `lib/features`. Shared database,
service, theme, and widget code lives under `lib/core`.

All diary content is stored locally in one encrypted `chronologe.db` database.
Media files are stored separately and encrypted before being written to disk.

## Run locally

```shell
flutter pub get
flutter run
```

The checked-in Firebase configuration targets the `chronologe-test` project
and the temporary `com.example.chronologe` Android/iOS identifier.

The app uses GPS automatically on an Android emulator. To test the timeline,
enable background location in ChronoLoge and set a distant point in the
emulator's Location controls. Under Settings → Diagnostics, the log shows the
location provider, movement distance, and whether a fix was saved.

## Deploy place photos and place search

Enable **Places API (New)** in `chronologe-test` and restrict a new API key to
that API. From the repository root, run the following in PowerShell. Enter the
key at the hidden secret prompt.

```powershell
firebase.cmd functions:secrets:set GOOGLE_PLACES_API_KEY --project chronologe-test
firebase.cmd deploy --only functions:lookupReviewedVenue --project chronologe-test
```

Place photo previews use the same callable and secret. Opening a preview may
use a Nearby Search request for the initial match and one Place Photos request
for the image. Later previews can look up photos using the saved Place ID.

The callable function runs in Mumbai and requires Firebase sign-in. Its runtime
service account needs object read/write access to the existing Firebase Storage
bucket for `server/venue-lookup-quota/`. Client Storage rules should keep this
prefix inaccessible. The function counts up to 25 Places lookups per UTC day
across all users and up to five per signed-in user. It does not persist the
coordinates sent to Google.

## Photo prompts

The phone decides by itself when to suggest adding a photo, so this needs no
deployed function. Enable **Allow notifications** and **Photo prompts** in
Settings and allow background location. The app asks after 10 minutes at a new
place Google can name, and after 30 minutes at other new places or ones last
visited over a month ago. It asks at most four times a day, an hour apart, not
at night, and never at saved places (Home, Work) or places like hospitals and
petrol stations. With **Demo mode** on, it asks at every new place right away.
Tapping the notification opens the visit in its timeline editor.

## Automatic diary summaries

Enable **Vertex AI API** in the Firebase project. The
`generateDiarySummary` function's runtime service account needs permission to
call Vertex AI and read and write quota counters in Firebase Storage under
`server/diary-summary-quota/`.

Enable **Automatic AI summaries** in **Settings → Automatic diary**. The
phone can draft a completed day when the background worker runs or the app
reopens. Gemini receives timeline text for the draft. If the user saved news
topics, a separate Gemini request looks them up with Google Search and writes a
short news snippet with links; it gets only the date and the topics. Google
includes 5,000 searches a month for free.
