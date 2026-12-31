# Expected Calls

Give an incoming number a temporary label such as “Repair shop · estimate” without adding a contact. This iPhone app preloads temporary numbers into a CallKit Call Directory extension. It only supplies caller ID labels. It never blocks or places a call.

## Try it on an iPhone

1. On iOS 17 or later, open Expected Calls. Choose **Open Phone settings** in the options menu and enable the extension under **Call Blocking & Identification**. If needed, find Phone in Settings under Apps on newer iOS versions or directly in Settings on older versions.
2. Paste a number or the sample signature below, enter a short label and check the normalized number. Save the label and confirm a successful caller ID refresh.
3. Remove the label at any time. Check for another successful refresh.

```text
Service desk
Tel: (617) 555-0123
```

The sample is fictional. Never dial it. It should preview as **+1 (617) 555-0123**. Paste a standalone number or part of a signature with up to 4,096 bytes. For several matches, pick the right number before saving. Common fax, reference and extension markers are filtered heuristically. For a missed match, type the ten-digit number directly. The parser checks basic North American number structure, not assignment or ownership. The local list holds up to 256 unique numbers. Search by label or part of a phone number, tap to edit or swipe to delete.

## Suggest calls from recent activity

Open **Options → Suggestion sources**. Start with Calendar and Reminders. Each source is off by default. Pull down to rescan. Tap a suggestion to review its number, label and expiry, or swipe to hide the number for a week. By default, only **Save** publishes a suggestion to Phone.

- **Calendar and Reminders** use EventKit. iOS requires full access for reads. Expected Calls never edits an item. It checks upcoming events and incomplete tasks over seven days, recent events, tasks up to a day overdue and recently changed undated reminders. Titles, notes, locations and telephone links can supply clues. Canceled events, declined events and completed tasks are skipped.
- **Apple Mail** works through a personal automation. Turn on Mail in Sources. In Shortcuts, create an **Email** automation for a trusted sender or account. Add **Suggest Calls from Mail**. For Email content, choose **Shortcut Input → Content**. Expand the action and pass **Shortcut Input → Subject** as Subject. Select **Run Immediately** for automatic imports. Check the last email time in Sources after a matching email arrives. This covers new matching mail only. It does not search the inbox.
- **Messages and other apps** work through **Suggest Calls from Text**. Enable Messages & text, then use a **Message** automation with the incoming content or a share sheet shortcut that accepts text. You can also paste an excerpt in Sources. No automation is installed by the app. iOS controls execution while locked.

A callback from a technician this afternoon ranks above a generic appointment next week. The same number across multiple sources strengthens the suggestion. If an appointment has no number, a distinctive pair of words like “Beacon Windows” in its title and one recent email subject can connect it to the line in that email. These guesses are marked **Possible match by name**. Competing lines prevent the link. A conference bridge, fax, outbound task, tracking number or marketing footer can still fool a heuristic. Review the number. Imported times show receipt, not a promised call time.

### Optional tools

- **On-device AI** uses Apple’s system model on compatible iPhones running iOS 26 or later with Apple Intelligence enabled and available. No API key or cloud fallback. It checks up to five nearby items per scan and one record per import. It can suggest a direction and category or pick an existing business and timing phrase for an event. It cannot generate a number or set the time window. Basic matching works with AI off or unavailable.
- **Find a business** starts from a suggested name, Options or the call editor. Check the name, enter a town or ZIP code and review the exact query before sending it to Apple Maps. Choose a listing by address, verify the +1 number and save it manually. A business may place calls from a different line. No location permission is requested.
- **Learn from reviews** uses approvals, hides and number corrections to rank future suggestions. It retains up to 256 decisions with numbers, dates, source types and generic categories locally. Weight halves after 30 days. Approvals expire at 90 days. Hides veto automatic use for seven days and corrections for 30. Turn the switch off or forget the history to erase decisions.
- **Automatic labels** must be enabled separately. A timed calendar event or reminder needs an incoming call cue and one unambiguous number. A second source must contain that exact number or learning must show approvals for two different occurrences on separate days within 30 days. Name matches, model output, Maps results and mail alone cannot qualify. The window opens an hour before the scheduled start and closes two hours after the end, capped at four hours after the start. A corroborating import may expire sooner. Up to 16 generic labels such as “Likely delivery” can be active. Manual labels take priority. Edit an automatic entry to keep it manually, or swipe to remove it. Removing all labels turns automation off.

All three switches start off, including on upgrade. With automation enabled, the app rechecks every minute while active and requests background refresh. iOS controls when that runs. A label can appear late, never appear or linger after expiry. **Refresh Expected Calls** in Shortcuts requests a fresh check. Neither identification nor an automatic match authenticates the caller.

**Local storage.** The host checks activity on activation, while open and when the event store changes. Calendar and reminder text stays in memory. For Shortcuts imports, it examines up to 16 KiB of content and retains up to 128 number records with times, activity cues, optional AI direction and category and salted fingerprints of subject word pairs in a protected, backup-excluded file outside the App Group. No raw email or message text is saved by Expected Calls. Imports expire after 72 hours. Cleanup runs on refresh or import. Turn off a source to clear its imports, or reset suggestions to clear all settings, hidden numbers and imports. Neither action removes caller labels you already approved.

## Shortcuts

Use **Expect a Call** with a single number, a label of up to 48 characters and a duration. This action requires device authentication and will not replace a duplicate number. **Refresh Expected Calls** prunes expired entries and asks Phone to refresh, returning a status string without caller details. You can run it by hand or add it to a personal automation. The app creates none. Do not store sensitive data in Shortcut inputs.

## What to expect

- **Matching.** iOS must receive the exact number. Hidden IDs, rotating switchboards and calls from another line can miss. Contacts take precedence. A label is a reminder, never proof of identity. Caller ID can be spoofed.
- **Screening.** The system controls whether the phone rings and where an identification label appears. Carrier spam filtering, screening, unknown caller settings, other caller ID services and Focus can change the result. The app requests no bypass.
- **Expiry.** Choose two minutes for testing, an hour, 24 hours, three or seven days, or a date and time. On save, removal, activation, manual refresh and foreground expiry, the app prunes its local list and requests a new system snapshot. The app requests background refresh from iOS at the next deadline and requests a retry if the system reload fails. iOS decides when or whether that work runs. CallKit receives no per-number deadline. Suspended apps, disabled extensions and failed reloads can leave a stale label. Reopen the app and check for successful refresh after expiry. For a sensitive deadline, remove the record and verify refresh while the extension is enabled.
- **Privacy.** Only the number, label, expiration and optional automatic flag are written to an atomic JSON file in the shared App Group. The app uses iOS file protection until first unlock. Pasted source text stays in memory. The system maintains its own directory copy and labels may be visible on the Lock Screen. Use generic labels. Business lookup sends a reviewed query to Apple Maps. No mailbox credentials, Contacts access or analytics. See Sources above for optional activity and import storage.

## Build and test

The checked-in Xcode project contains an iPhone app, a Call Directory extension and a shared scheme. No package manager or project generator is required. Run the portable tests with a C11 compiler and Python 3. On macOS the script also runs Swift tests for signature extraction, duplicate and stale edits, search, previous data, deletion, ranking, source agreement, false positives, consent, storage and expiry. They cover 20 input cases, duplicate detection, expiry, stale snapshots, sorting, bounds, 2,000 seeded comparisons and project wiring.

```sh
bash Scripts/test.sh
xcodebuild -project ExpectedCalls.xcodeproj -scheme ExpectedCalls \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath ../ExpectedBuild -archivePath ../ExpectedCalls.xcarchive \
  CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION=42 archive
```

The Swift suites also test constrained model output, business queries, cold upgrades, feedback retention, automatic windows and manual priority. Model execution, live listings and real incoming calls need a compatible device.

For a signed build, provision both targets with the same App Group. Change the project-level `EXPECTED_BASE` setting if using your own identifiers. It defaults to `org.pinney.ExpectedCalls`. The extension appends `.Directory` and the group prepends `group.`. Supply a development team in Xcode or at build time. Keep credentials outside the repository.

## Physical acceptance test

Automated tests do not demonstrate incoming-call behavior.

1. With the extension disabled, save the synthetic example for two minutes. Require a local-only status. Enable the extension, return and require a successful refresh. Paste two numbers and confirm you must choose one before saving. Edit the label, search by the last digits and check the updated label. Keep the app active and check that the entry disappears at expiry with a new successful refresh.
2. On an authorized test iPhone with a controlled inbound line absent from Contacts, start with screening and Focus off. Confirm the baseline has no label. Add the actual test line and verify a successful refresh. Receive one test call locked and one unlocked. Require the approved label on the incoming screen, not just in Recents.
3. Remove the entry and require a successful refresh. Verify the next call has no app label. Repeat with two-minute expiry while the app is suspended. Record whether the old label survives before reopening. After reopening and a successful refresh, require no label.
4. Repeat with an existing lab contact, screening and unknown caller silencing separately. Record the displayed name and ringing behavior. Test carrier spam only with an existing safe fixture. Restore test settings and remove all records with the extension still enabled.

5. Run **Expect a Call** on the test device and try the same number twice. Require a duplicate error. Check the status returned by **Refresh Expected Calls** while locked after first unlock and after disabling the extension. Do not assume a locked refresh will succeed.

6. With all sources off, confirm manual entry works and neither suggestion Shortcut imports anything. Allow one EventKit source and deny the other. Confirm a synthetic appointment in an allowed calendar with “Technician will call from 617-555-0123” appears once. Check that a declined event and a completed reminder are absent. Revoke access and return to verify removal.
7. Enable Mail and run **Suggest Calls from Mail** with subject “Beacon Windows” and content “Office: 617-555-0123”. Add an event titled “Beacon Windows estimate” with no number. Expect a possible match by name. Repeat the import with a different line. Expect no inferred number. Try an exact match, hide it, restore it and confirm no change to caller ID before Save. Clear imports and confirm saved labels survive.

8. With all three optional switches off, upgrade a previous install and confirm that existing labels survive. Enable AI on an eligible phone. Verify a real incoming example and an outbound task. Disable Apple Intelligence and confirm ordinary rules continue working.
9. Try a numberless “Appointment with Harbor Plumbing” event. Check the Maps preview, cancel, then search with an area. A listing must open an editable draft and never save itself.
10. With automatic labels enabled, create a timed event due in 30 minutes with “Technician will call from 617-555-0123”. Add the same number through a trusted text import. Refresh and verify one generic automatic label. Clear imports, refresh and verify it disappears. Repeat with a manual label for the number and verify it survives. Enable learning, review a suggestion and clear the history.

## Apple references

[Caller identification and Contacts](https://developer.apple.com/documentation/callkit/identifying-and-blocking-calls) · [Directory entries](https://developer.apple.com/documentation/callkit/cxcalldirectoryextensioncontext) · [Extension manager](https://developer.apple.com/documentation/callkit/cxcalldirectorymanager) · [iPhone settings](https://support.apple.com/guide/iphone/screen-and-block-calls-iphe4b3f7823/ios)

[EventKit permissions](https://developer.apple.com/documentation/eventkit/accessing-the-event-store) · [Email and Message triggers](https://support.apple.com/guide/shortcuts/communication-triggers-apdd711f9dff/ios)
