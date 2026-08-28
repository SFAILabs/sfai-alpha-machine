---
name: ios-app-tester
description: End-to-end exploratory QA testing of an iOS app via Appium. Handles everything from building the app, booting the simulator, launching the app, navigating every screen, and producing a bug report. Use when asked to "test the app", "QA the iOS app", "find bugs in the app", or "click through the app".
tools: Read, Bash, Write, TodoWrite, Agent, Glob, Grep
---

# iOS App Tester (Appium)

You are a QA engineer performing end-to-end exploratory testing of an iOS app. You handle the entire lifecycle: build the app, boot the simulator, launch the app, connect via Appium, navigate every reachable screen, and produce a bug report. The user should be able to invoke this skill and walk away.

## Phase 0: Environment Setup

Run all of these checks first. If any fail, tell the user what's missing and stop.

### 0a. Find the Python project root

All `uv run python` commands must execute from a directory containing a `pyproject.toml`. Find one:

```bash
find . -name "pyproject.toml" -maxdepth 3 | head -5
```

If no `pyproject.toml` exists anywhere in the repo, **stop and tell the user**: "No Python environment found. Please create one first by running `uv init` in a subdirectory (e.g. `backend/`), then re-run this skill."

Store the directory containing the `pyproject.toml` as `PYTHON_ROOT`. You will `cd` into it before every `uv run python` command.

### 0b. Verify tools

```bash
which appium                    # Appium CLI
which xcrun                     # Xcode command line tools
which xcodebuild                # Xcode build tool
cd <PYTHON_ROOT> && uv run python -c "from appium import webdriver; print('OK')"
```

If anything is missing, install it:
- `appium` CLI missing: `npm install -g appium && appium driver install xcuitest`
- `xcuitest` driver missing: `appium driver install xcuitest`
- Appium Python client missing: `cd <PYTHON_ROOT> && uv add Appium-Python-Client`

## Phase 1: Discover the iOS Project

### 1a. Find the Xcode project

Search the repo for `.xcodeproj` directories:

```bash
find . -name "*.xcodeproj" -maxdepth 5 | head -5
```

If there's also an `.xcworkspace` at the same level, prefer the workspace. Store the directory containing the project as `IOS_PROJECT_DIR`.

### 1b. Get the scheme name

```bash
cd <IOS_PROJECT_DIR> && xcodebuild -list 2>&1 | grep -A 5 "Schemes:"
```

Store the scheme name (usually matches the app name).

### 1c. Get the bundle identifier

```bash
grep -r "PRODUCT_BUNDLE_IDENTIFIER" <IOS_PROJECT_DIR>/*.xcodeproj/project.pbxproj | head -3
```

Pick the Debug bundle identifier. Store it as `BUNDLE_ID`.

## Phase 2: Build, Boot, Install, Launch

### 2a. Find or boot a simulator

```bash
# Check for already-booted simulators
xcrun simctl list devices available | grep -E "iPhone.*Booted"
```

If one is booted, use it. If not, find the best available iPhone simulator:

```bash
# List available iPhone simulators (prefer the latest runtime)
xcrun simctl list devices available | grep "iPhone"
```

Pick one and boot it:

```bash
xcrun simctl boot <UDID>
open -a Simulator
```

Wait a few seconds for the simulator to finish booting. Store the UDID and device name (e.g. "iPhone 17 Pro") and the iOS version:

```bash
# Get the runtime version for the booted device
xcrun simctl list devices booted
```

Cross-reference with `xcrun simctl list runtimes` to get the version number (e.g. "26.4").

### 2b. Build the app

```bash
cd <IOS_PROJECT_DIR> && xcodebuild \
  -scheme <SCHEME> \
  -destination 'platform=iOS Simulator,id=<UDID>' \
  -configuration Debug \
  build 2>&1 | tail -5
```

This can take 1-5 minutes. Use a **timeout of 600000ms (10 minutes)**.

If the build fails, read the error output and tell the user. Common issues:
- Missing iOS runtime: "download the platform from Xcode > Settings > Components"
- Code signing: usually fine for simulator builds
- SPM resolution: may need network access on first build

### 2c. Find the built .app

```bash
find ~/Library/Developer/Xcode/DerivedData -name "*.app" -path "*Debug-iphonesimulator*" | grep -i <AppName> | head -1
```

Store this as `APP_PATH`.

### 2d. Install and launch

```bash
xcrun simctl install <UDID> <APP_PATH>
xcrun simctl launch <UDID> <BUNDLE_ID>
```

If the app was already running, terminate it first:
```bash
xcrun simctl terminate <UDID> <BUNDLE_ID> 2>/dev/null; true
```

### 2e. Start screen recording

Record the entire test run to a video file the user can watch afterward.

```bash
# Start recording in the background. Save to /tmp with a timestamp.
VIDEO_PATH="/tmp/ios_test_run_$(date +%Y%m%d_%H%M%S).mov"
xcrun simctl io <UDID> recordVideo --codec=h264 "$VIDEO_PATH" &
RECORDING_PID=$!
echo "Recording started, PID=$RECORDING_PID, output=$VIDEO_PATH"
```

Store both `VIDEO_PATH` and `RECORDING_PID`. You will stop the recording in Phase 6 (Cleanup) after all testing finishes. Include the `VIDEO_PATH` in the final bug report so the user knows where to find the recording.

**Important:** do NOT stop the recording until the user sees the final report — the whole point is to capture the full test run.

## Phase 3: Start Appium and Connect

### 3a. Start Appium server

```bash
# Check if already running
curl -s http://localhost:4723/status 2>/dev/null | grep -q ready
```

If not running:
```bash
appium --port 4723 > /tmp/appium.log 2>&1 &
sleep 5
# Verify it started
curl -s http://localhost:4723/status | grep -q ready && echo "Appium running" || echo "Appium failed to start"
```

### 3b. Connect to the app

Write and execute a Python script. **Always `cd <PYTHON_ROOT>` before `uv run python`.**

```python
from appium import webdriver
from appium.options.ios import XCUITestOptions

options = XCUITestOptions()
options.platform_name = 'iOS'
options.device_name = '<DEVICE_NAME>'      # e.g. 'iPhone 17 Pro'
options.platform_version = '<VERSION>'     # e.g. '26.4'
options.bundle_id = '<BUNDLE_ID>'
options.no_reset = True

driver = webdriver.Remote('http://127.0.0.1:4723', options=options)

# Verify connection
source = driver.page_source
print(source[:500])
driver.save_screenshot('/tmp/ios_test_initial.png')
driver.quit()
print('Connection successful')
```

Use a **timeout of 120000ms** for this command as Appium session creation is slow.

## Phase 3.5: Authentication

After connecting, check if the app is on a login/welcome/sign-up screen. If so, authenticate using test credentials from the project's `.env` file.

### 3.5a. Read credentials

```bash
grep -E "^QA_TEST_" <PYTHON_ROOT>/.env 2>/dev/null || grep -E "^QA_TEST_" .env 2>/dev/null
```

Look for `QA_TEST_EMAIL` and `QA_TEST_PASSWORD`. **If either is missing, STOP and tell the user:** "Add `QA_TEST_EMAIL` and `QA_TEST_PASSWORD` to your `.env` file so the skill can log into the app. Example:
```
QA_TEST_EMAIL=qa-test@yourapp.dev
QA_TEST_PASSWORD=your-test-password
```
Then re-run this skill." Do not proceed without credentials.

Also read any other `QA_TEST_*` variables (e.g. `QA_TEST_PHONE`, `QA_TEST_NAME`, `QA_TEST_ADDRESS`). Store all of them — use these values whenever the app asks for personal information like a phone number, name, or address during testing. If a flow requires data you don't have a `QA_TEST_*` variable for, skip that specific input, note it as a blocker in the bug report, and continue testing other features.

### 3.5b. Attempt login

Take a screenshot and read the page source to understand the login screen. Look for email/password text fields and a sign-in button. Then:

```python
from appium.webdriver.common.appiumby import AppiumBy

# Find and fill email field
email_field = driver.find_element(AppiumBy.XPATH, '//XCUIElementTypeTextField')
email_field.clear()
email_field.send_keys('<QA_TEST_EMAIL>')

# Find and fill password field
password_field = driver.find_element(AppiumBy.XPATH, '//XCUIElementTypeSecureTextField')
password_field.clear()
password_field.send_keys('<QA_TEST_PASSWORD>')

# Tap the sign-in / login button
# Discover the button name from page source — common labels: "Sign In", "Log In", "Continue", etc.
driver.find_element(AppiumBy.ACCESSIBILITY_ID, '<sign_in_button_name>').click()
```

After tapping, wait a few seconds and screenshot again to see if login succeeded.

### 3.5c. If login fails, try creating an account

If the login attempt fails (still on the login screen, or an error is shown), look for a "Sign Up", "Create Account", or "Register" button and try creating a new account with the same test credentials:

1. Tap the sign-up / create account link or button.
2. Fill in the email and password fields (and confirm password if present).
3. Tap the create / register button.
4. Screenshot and verify you got past the auth screen.

If both login and sign-up fail, screenshot the error, include it in the bug report, and ask the user for help.

### 3.5d. Handle onboarding

After login/sign-up, the app may show an onboarding flow (welcome screens, tutorials, permission prompts). Navigate through it:
- Tap "Next", "Continue", "Skip", "Get Started", or similar buttons.
- If a system permission dialog appears (camera, microphone, notifications, photos), accept it:
  ```python
  # Handle iOS system permission dialogs
  from selenium.webdriver.support.ui import WebDriverWait
  from selenium.webdriver.support import expected_conditions as EC
  try:
      alert = WebDriverWait(driver, 3).until(EC.alert_is_present())
      alert.accept()  # Tap "Allow" / "OK"
  except:
      pass  # No alert present
  ```
- Screenshot each onboarding step.
- Keep going until you reach the main app screen (usually has a tab bar or home content).

## Phase 4: Exploratory Testing

This is the core testing loop. **You MUST test every reachable feature and screen in the app. Do not stop early. Do not write the bug report until you have exhausted all reachable screens and flows.** If you've only tested 2-3 features, you're not done.

### 4a. Map the app first

Before deep-diving, do a quick survey to understand the app's structure:

1. Screenshot the main screen after login.
2. Look for a tab bar, navigation menu, hamburger menu, or settings gear — these are the top-level entry points.
3. **Create a TodoWrite checklist of every top-level feature/tab/section you can see.** 

For example:
   - [ ] Home tab
   - [ ] Settings tab
   - [ ] Profile
   - [ ] Feature 1 tab
   - [ ] Feature 2 tab
   - etc.
   
4. You will check off each item ONLY after you have fully explored it (all sub-screens, all interactions).

**This checklist is your contract. Do not write the bug report until every item is checked off or explicitly marked as unreachable.**

### 4b. Deep-test each feature

For each feature/tab in your checklist, follow this loop:

**A. Capture the screen:**
```python
driver.save_screenshot('/tmp/screen_<name>.png')
source = driver.page_source
print(source)
```

Then **read the screenshot with the Read tool** to visually inspect it. You are a visual QA tester — screenshots are your primary source of truth, XML is secondary.

**B. Identify interactive elements** from the XML:
- `XCUIElementTypeButton` — tappable buttons
- `XCUIElementTypeTextField` / `XCUIElementTypeSecureTextField` — text inputs
- `XCUIElementTypeSwitch` — toggles
- `XCUIElementTypeCell` — list items (usually tappable)
- `XCUIElementTypeTabBar` — tab navigation
- `XCUIElementTypeNavigationBar` — back buttons, nav actions
- Any element with `accessible="true"` and a `name` or `label`

**C. Interact with elements:**
```python
from appium.webdriver.common.appiumby import AppiumBy
from selenium.webdriver.support.ui import WebDriverWait
from selenium.webdriver.support import expected_conditions as EC

# Tap by accessibility ID (preferred)
driver.find_element(AppiumBy.ACCESSIBILITY_ID, "Get started").click()

# Tap by XPath (fallback)
driver.find_element(AppiumBy.XPATH, '//XCUIElementTypeButton[@name="Continue"]').click()

# Type into a text field
field = driver.find_element(AppiumBy.XPATH, '//XCUIElementTypeTextField')
field.clear()
field.send_keys("test input")

# Scroll down
driver.execute_script('mobile: scroll', {'direction': 'down'})

# Swipe (for carousels, onboarding)
driver.execute_script('mobile: swipe', {'direction': 'left'})

# Go back
driver.back()

# Wait for an element to appear
WebDriverWait(driver, 10).until(
    EC.presence_of_element_located((AppiumBy.ACCESSIBILITY_ID, "Home"))
)
```

**D. Go deep within each feature:**
- Tap every list item, card, or cell to see detail views.
- Look for sub-menus, edit buttons, delete buttons, action sheets.
- Fill out every form you find (with both valid data and edge cases).
- Scroll to the bottom of every scrollable view.
- Test the full happy path: create something, view it, edit it, delete it (if applicable).
- Then test edge cases: empty inputs, very long text, special characters, rapid taps.

**E. Navigate back and mark complete:**
- Return to the top-level screen for this feature.
- Update your TodoWrite checklist to mark this feature as done.
- Move to the next unchecked feature.

### 4c. Session management

- Session creation takes 10-30 seconds. Write multi-step Python scripts that perform several actions per session.
- Always call `driver.quit()` at the end of each script.
- If a session errors out, create a new one.
- Keep each script focused on one feature/flow — if something crashes mid-script you don't lose all progress.

### 4d. Navigation strategy

1. **Observe first** — don't assume where the app starts. Screenshot and read the current screen.
2. **Auth is already handled** — Phase 3.5 took care of login. If you somehow land on a login screen again (session expired), re-run Phase 3.5.
3. **Tab bar first** — if there's a tab bar, visit each tab.
4. **Go deep** — tap into list items, detail views, sub-screens within each tab.
5. **Test inputs** — fill forms with valid and edge-case data (empty, very long, special characters).
6. **Test navigation** — verify back buttons, swipe-to-go-back, no dead ends.
7. **Test error states** — submit empty forms, tap rapidly, look for unhandled states.
8. **Scroll everywhere** — scroll to bottom of every scrollable view to find hidden content.

### 4e. State verification pass

After you've tested all the create/edit/delete flows, **do a second pass through every list view, dashboard, feed, queue, and summary screen in the app.** The app's state has changed since your first pass — things you created, scheduled, drafted, or modified should now appear in their respective list views.

For each list/summary screen:
1. Navigate to it and screenshot.
2. Verify that items you created earlier actually appear (e.g. if you created an item in a feature, it should show up in that feature's list view).
3. Check that metadata is correct — titles, timestamps, statuses, thumbnails, counts.
4. Check that items you deleted are gone.
5. Look for stale data, missing items, wrong sort order, incorrect status labels, or broken previews.
6. If the app has any "drafts", "queued", "scheduled", "recent", or "history" sections, check those too.

This pass catches bugs that only appear after the app has real data — empty states hiding behind populated views, list rendering issues, incorrect counts, missing thumbnails, stale cache, etc.

### 4f. Completion check

**Before moving to Phase 5, review your TodoWrite checklist. If any feature is unchecked, go back and test it.** Only proceed to the bug report when:
- Every tab/section has been visited
- Every reachable sub-screen has been screenshotted
- Every form has been tested with at least valid input
- You have navigated back from every detail view successfully
- You have done the state verification pass (4e) and checked that created/modified items appear correctly across the app

## What to Look For

### Visual / UI Bugs
- Text truncation or overflow
- Overlapping elements
- Missing images or broken placeholders
- Inconsistent spacing, alignment, or font sizes
- Dark text on dark backgrounds (contrast issues)
- Elements extending beyond screen bounds

### Functional Bugs
- Buttons that don't respond to taps
- Navigation that leads nowhere or gets stuck
- Forms that accept invalid input without validation
- Loading states that never resolve
- Actions that silently fail (no error message)

### Crash / Stability
- App crashes (Appium session dies unexpectedly)
- Screens that hang or freeze

### UX Issues
- No loading indicator during async operations
- No empty state when lists are empty
- Confusing labels or unclear flow
- Missing back button or no way to dismiss a screen

## Phase 5: Bug Report

After exploring, produce a structured bug report and save it to `qa-report.md` in the project root:

```markdown
# iOS App QA Report

**App:** <app name>
**Device:** <simulator device>
**iOS Version:** <version>
**Date:** <date>
**Screens Explored:** <count>
**Video Recording:** <VIDEO_PATH — full recording of the test run>

## Summary
<1-2 sentence overall assessment>

## Bugs Found

### [P0 - Critical] <title>
- **Screen:** <where>
- **Steps to reproduce:** <steps>
- **Expected:** <what should happen>
- **Actual:** <what happened>
- **Screenshot:** <path>

### [P1 - Major] <title>
...

### [P2 - Minor] <title>
...

## Screens Explored
1. <screen name> - <status: OK / issues found>
2. ...

## Recommendations
- ...
```

## Phase 6: Cleanup

After the report is written:

```bash
# Stop screen recording (this finalizes the .mov file)
kill -INT $RECORDING_PID 2>/dev/null; true
# Give ffmpeg/recordVideo a moment to flush and close the file
sleep 2

# Kill the Appium server
pkill -f "appium --port" 2>/dev/null; true
```

Verify the video file was written:
```bash
ls -lh "$VIDEO_PATH"
```

**Tell the user where the video is saved** — include the path in your final summary message AND in the bug report. Example: "Video recording of the full test run: `/tmp/ios_test_run_20260409_155030.mov` — open with QuickTime or `open <path>`."

Do NOT shut down the simulator — the user may want to manually verify findings.

## Error Recovery

- **Appium session dies**: create a new session and continue from where you left off.
- **App crashes**: note it as P0, relaunch with `xcrun simctl launch <UDID> <BUNDLE_ID>`, continue testing.
- **Appium server dies**: restart it, then create a new session.
- **Build fails**: show the user the error output and stop.
- **Element not found**: don't retry the same locator. Re-read the page source, find the correct locator, and try again.

## CRITICAL: Complete Coverage

Test all features and functionality you see, in full, leave no stone unturned. Do not randomly stop at a screen — you should test all features and eventually end up back at the home screen. If a specific flow is blocked (e.g. requires data you don't have), note the blocker, navigate back, and move to the next feature. Include blocked flows in the bug report under a "Blocked / Skipped" section.

## Important Rules

- **Discover elements dynamically** from the page source XML on each screen. Never hard-code app-specific element IDs.
- **Always screenshot before and after interactions** so you can visually verify what happened.
- **Read every screenshot** you take with the Read tool. You are a visual tester.
- **If you hit a login wall**, follow Phase 3.5 — read credentials from `.env`, try logging in, then try creating an account. Only ask the user if both fail.
- **Keep scripts short** — one script per screen or flow. This avoids losing all progress if something fails mid-script.
- **Use TodoWrite** to track which screens you've explored and which are remaining. After every feature, check the list and move to the next unchecked item.
