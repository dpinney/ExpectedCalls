# Expected Calls

Give an incoming number a temporary label such as “Repair shop · estimate” without adding a contact. This iPhone app preloads approved numbers into a CallKit Call Directory extension. It only supplies caller ID labels. It never blocks or places a call.

## Try it on an iPhone

1. On iOS 17 or later, open Expected Calls. Use **Open Phone Settings** and enable the extension under **Call Blocking & Identification**. If needed, find Phone in Settings under Apps on newer iOS versions or directly in Settings on older versions.
2. Paste a number or the sample signature below, enter a short label and check the normalized number. Save the label and confirm a successful caller ID refresh.
3. Remove the label at any time. Check for another successful refresh.

```text
Service desk
Tel: (617) 555-0123
```

The sample is fictional. Never dial it. It should preview as **+16175550123**. Accepted input is a standalone North American number with ten digits or country code 1, or a paste containing one line starting with `Tel:`, `Phone:`, `Mobile:` or `Callback:`. Two tagged lines, extensions, non-+1 country codes and inputs over 4,096 bytes are rejected. The parser checks basic number structure, not assignment or ownership. The local list holds up to 256 unique numbers.

## What to expect

- **Matching.** iOS must receive the exact number. Hidden IDs, rotating switchboards and calls from another line can miss. Contacts take precedence. A label is a reminder, never proof of identity. Caller ID can be spoofed.
- **Screening.** The system controls whether the phone rings and where an identification label appears. Carrier spam filtering, screening, unknown caller settings, other caller ID services and Focus can change the result. The app requests no bypass.
- **Expiry.** Choose two minutes, one hour, one day or seven days. On save, removal, activation, manual refresh and foreground expiry, the app prunes its local list and requests a new system snapshot. CallKit receives no per-number deadline. Suspended apps, disabled extensions and failed reloads can leave a stale label. Reopen the app and check for successful refresh after expiry. For a sensitive deadline, remove the record and verify refresh while the extension is enabled.
- **Privacy.** Only the approved number, label and expiration are written to an atomic JSON file in the shared App Group. The app uses iOS file protection until first unlock. Pasted source text stays in memory. The system maintains its own directory copy and labels may be visible on the Lock Screen. Use generic labels. No network client, mailbox, calendars, Contacts access or analytics.

## Build and test

The checked-in Xcode project contains an iPhone app, a Call Directory extension and a shared scheme. No package manager or project generator is required. Run the portable tests with a C11 compiler and Python 3. They cover 20 input cases, duplicate detection, expiry, stale snapshots, sorting, bounds, 2,000 seeded comparisons and project wiring.

```sh
bash Scripts/test.sh
xcodebuild -project ExpectedCalls.xcodeproj -scheme ExpectedCalls \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath ../ExpectedBuild -archivePath ../ExpectedCalls.xcarchive \
  CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION=42 archive
```

For a signed build, provision both targets with the same App Group. Change the project-level `EXPECTED_BASE` setting if using your own identifiers. It defaults to `org.pinney.ExpectedCalls`. The extension appends `.Directory` and the group prepends `group.`. Supply a development team in Xcode or at build time. Keep credentials outside the repository.

## Physical acceptance test

Automated tests do not demonstrate incoming-call behavior.

1. With the extension disabled, save the synthetic example for two minutes. Require a local-only status. Enable the extension, return and require a successful refresh. Confirm a second tagged number prevents saving. Keep the app active and check that the entry disappears at expiry with a new successful refresh.
2. On an authorized test iPhone with a controlled inbound line absent from Contacts, start with screening and Focus off. Confirm the baseline has no label. Add the actual test line and verify a successful refresh. Receive one test call locked and one unlocked. Require the approved label on the incoming screen, not just in Recents.
3. Remove the entry and require a successful refresh. Verify the next call has no app label. Repeat with two-minute expiry while the app is suspended. Record whether the old label survives before reopening. After reopening and a successful refresh, require no label.
4. Repeat with an existing lab contact, screening and unknown caller silencing separately. Record the displayed name and ringing behavior. Test carrier spam only with an existing safe fixture. Restore test settings and remove all records with the extension still enabled.

## Apple references

[Caller identification and Contacts](https://developer.apple.com/documentation/callkit/identifying-and-blocking-calls) · [Directory entries](https://developer.apple.com/documentation/callkit/cxcalldirectoryextensioncontext) · [Extension manager](https://developer.apple.com/documentation/callkit/cxcalldirectorymanager) · [iPhone settings](https://support.apple.com/guide/iphone/screen-and-block-calls-iphe4b3f7823/ios)
