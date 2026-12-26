<!--
DRAFT. Not published. Before hosting at https://roll.delavalom.com/privacy:
- replace {{CONTACT_EMAIL}}, {{EFFECTIVE_DATE}} and {{DEVELOPER_NAME}} (the seller name on the App Store);
- re-check every statement against the shipping build (the source notes at the end of this file say where each
  one comes from), then delete the notes.
-->

# Roll Privacy Policy

Effective date: {{EFFECTIVE_DATE}}

Roll is a photo cleanup and search app for iPhone made by {{DEVELOPER_NAME}} ("we"). This policy explains what happens to your
information when you use Roll. The short version: your photos are analyzed on your iPhone and are never uploaded.
We don't run analytics, we don't track you, and we don't have accounts.

## Your photos stay on your iPhone

Roll asks for access to your photo library so it can find things you may want to delete, move to an album or
shrink ("squish"), and find the photos you describe (Find). All of that analysis runs on your device:

- Roll reads your photos and videos through Apple's Photos framework and analyzes them on your iPhone, using an AI
  model that runs on the device and Apple's on-device Vision and Sensitive Content Analysis frameworks.
- No photos, videos, thumbnails, embeddings (the numbers the AI model computes from a photo), or the descriptions
  you type are sent to us or to anyone else.
- To find a trip or a place, Roll reads where and when each photo was taken from the photo's own information in your
  library (the location your camera saved with it, if any). Place names come from a list of places built into the app
  (from GeoNames), so Roll works out which city or country a photo is in on your iPhone, without looking anything up
  online. Roll doesn't use Location Services and never asks where you are now.
- If you use iCloud Photos, some of your photos may only be in iCloud. Roll checks that you are on Wi-Fi, then
  downloads from your own iCloud Photos library, only in these cases. Without asking first: to show you a photo in a
  swipe pile (or one of the next few) when your iPhone has no image of it, and to show you a photo full screen when
  your iPhone only has a small image of it. Only if you turn it on: to analyze photos from their originals while your
  iPhone is charging ("Improve with iCloud originals"), and to squish an original that is only in iCloud. For a
  squish, Roll checks for Wi-Fi when you start: if you leave Wi-Fi before it is done, it can go on over mobile data.
  These downloads are between your device and Apple, as part of iCloud Photos.

## What Roll stores on your iPhone

Roll keeps its working data in the app's own private storage on your iPhone:

- an index of your library: item identifiers, dates, sizes and types, where each photo was taken (the latitude and
  longitude saved with it, if any), and the results of the on-device analysis (for example blur and quality scores,
  image fingerprints used to find duplicates, words read in screenshots and documents, scene labels such as "beach"
  or "dog", the trips and moments your photos group into with their place names, and AI embeddings);
- the albums you ask Roll to keep up to date: the search and the album name;
- your swipefiles: their names, the descriptions you type, your swipe decisions, and small models trained on your
  device from those decisions;
- a record of your squishes (which item, which copy, when, and both file sizes), so an interrupted squish can be
  finished or undone and Roll doesn't offer to squish its own copies. Until about 30 days after a squish is done, it
  also holds the dates, place and albums of both, used to check the copy against the original;
- a count of the cleanups you have used on the free tier, and running totals of how many items and about how much
  space you have cleared;
- how many days in a row you went through "On this day";
- while the "On this day" widget is on your Home Screen, small copies of up to 7 photos you marked as favorites (one per
  day, for the days ahead), with how many photos each day has and their years. They are removed the next time you open
  Roll after you remove the widget;
- the downloaded AI model.

The AI embeddings, the AI model and the widget's copies are excluded from iCloud and computer backups. The rest of the index (including
the image fingerprints, photo locations, words, scene labels, your swipefiles and the descriptions you typed) is stored in a database that is not
excluded, so if you back up your iPhone to iCloud or to a computer, it is included in that backup, which is stored
by Apple or on your computer and not by us.

When a photo or video leaves your library, or you give Roll limited access that leaves it out, Roll removes its AI
embedding, words and scene labels. It keeps the rest for about 30 days, because a photo can come back from Recently
Deleted. After that, the next time you open Roll and it reads your library, it clears where and when the photo was
taken, its image fingerprints, its scores and everything else in the index about it. What stays is its identifier,
whether it was a photo or a video, the day it went, your swipe decisions, the small models trained from them, and the
record of its squish if there was one. A backup made before then keeps what it held. If you turn off Roll's photo
access completely, Roll keeps what it stored until you turn it on again or delete the app.

Everything Roll stores is deleted when you delete the app.

## Network connections Roll makes

Roll connects to the internet for two things only. (Downloads from your own iCloud Photos library, described above, are
made by Apple's Photos.)

**Downloading the AI model.** The first time Roll needs its AI model, it downloads the model files from Hugging Face
(huggingface.co), which may serve them through its content delivery network. It downloads them again when an app update
brings a new version of the model. Like any web server, Hugging Face sees
your device's IP address and the request (which files are being downloaded, plus standard technical details such as
the app name and iOS version that iOS adds to web requests). Roll sends nothing about you or your photos in that
request. Hugging Face's handling of this information is covered by its own privacy policy.

**Purchases.** Roll uses RevenueCat to handle the Roll Pro purchase, and Apple processes all payments. When the app
starts, shows the paywall, or you buy or restore Roll Pro, Roll's purchase component sends to RevenueCat:

- a random, anonymous app user ID created on your device (it isn't linked to your name, email or Apple Account by us);
- your purchase details from Apple (transactions and receipts);
- technical information: the identifier for vendor (an ID iOS gives each developer's apps on your device), device
  model, iOS version, app version, preferred languages, App Store country, and your IP address as part of the
  connection.

RevenueCat uses this to tell Roll whether you have Roll Pro. Apple handles the payment itself under Apple's own
privacy policy; we never see your payment details. RevenueCat's handling is covered by its privacy policy.

## What we don't do

- No accounts. You never sign up or log in.
- No analytics, advertising or tracking SDKs. We don't track you across apps or websites, and we don't use the
  advertising identifier.
- No selling or sharing of your information with third parties, other than the service providers above
  (Hugging Face for the model download, RevenueCat and Apple for the purchase) doing the jobs described.

## Face ID

If you lock your Private swipefile, Roll asks iOS to check your Face ID or passcode. iOS does the check and only
tells Roll whether it succeeded. Roll never receives your face data.

## Children

Roll is not directed at children under 13, and we don't knowingly collect personal information from children.

## Your choices

- You can change or remove Roll's photo access at any time in Settings > Privacy & Security > Photos.
- You can delete everything Roll stores on your iPhone by deleting the app.
- We don't hold your photos or an account for you. To ask about the purchase records RevenueCat keeps for
  Roll, or to have them deleted, contact us at the address below.

## Changes

If we change this policy, we will update it here and change the effective date above.

## Contact

Questions about this policy: {{CONTACT_EMAIL}}

<!--
Source notes (for maintainers; delete when publishing):
- On-device analysis, no photo upload: AGENTS.md rule "No network except the model download (ModelInstall's
  BackgroundTransport) and RevenueCat. No analytics SDKs."; App/PrivacyInfo.xcprivacy declares no tracking and no collected data.
- iCloud downloads: every path is listed in PRODUCT_GUARDRAILS.md ("Download from iCloud only in these cases").
  "Make a video" can download too, but ships off (Features.memoryVideos): add it here before turning it on.
- Photos that left the library: Store/Repositories+Forget.swift, run by the full sync (Indexer/Indexer+Forget.swift);
  rule and guards in docs/data-rules/deleted-photos.md. Words and labels go by trigger (Schema v10, v12), vectors by
  Indexer.purgeDeletedVectors, events by the next event pass (Repositories.replaceEvents).
- Storage: Store/Database.swift (Application Support/Roll/roll.sqlite, NOT excluded from backup; tables asset with
  featurePrint, swipefile with prompts and classifier, decision, quota, squishJournal, squishRefusal).
  Store/VectorStore.swift (Application Support/Roll/Index, isExcludedFromBackup = true).
  ModelInstall/ModelFolders.swift (Application Support/RollModel: the downloaded archive and its files while it
  installs, then only a small marker; isExcludedFromBackup = true) and EmbeddingGemma ModelStore/Installer (Application
  Support/EmbeddingGemma, the compiled model, isExcludedFromBackup = true).
  Squish scratch files are in the temporary directory.
- Hugging Face: ModelInstall/PublishedModel.swift (huggingface.co/<repo>/resolve/<commit>/manifest.json and one .aar),
  background URLSession (BackgroundTransport.swift) with default headers; Wi-Fi only unless the person chooses mobile
  data. A new model revision in an app update downloads again.
- RevenueCat: App/Entitlements.swift (Purchases.configure with the public key, no custom user ID, no attributes).
  purchases-ios 5.x HTTPClient default headers include X-Apple-Device-Identifier (identifierForVendor), device
  model, OS and app version, preferred locales and storefront.
- Face ID: LocalAuthentication in App/Features/Swipefiles/SwipefileListModel.swift.
- Find (1.1): Store/Schema.swift v10 (assetText: words read in screenshots and utility images), v11 (asset.lat/lon from
  PHAsset.location, event with city/admin1/country, savedSearch with query and albumName), v12 (assetTag Vision scene
  labels). Place names: Places/Gazetteer.swift over the bundled Resources/places.z (GeoNames, CC-BY 4.0, NOTICE);
  no CLGeocoder, no Location Services, no NSLocation usage string.
-->
