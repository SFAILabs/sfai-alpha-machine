---
name: setup-browser-cookies
description: "Import browser cookies into the headless Playwright session for QA testing authenticated pages. Guides manual cookie export from Chrome, Arc, Brave, or Edge DevTools, then injects via Playwright. Use before QA testing pages that require login."
argument-hint: "[domain]"
allowed-tools: Bash, Read, AskUserQuestion
---

# Setup Browser Cookies

Import logged-in sessions from your real browser into the headless Playwright session for QA testing of authenticated pages.

## How it works

1. Guide the user to export cookies from their browser
2. User pastes cookie JSON into the conversation
3. Inject cookies into the Playwright session via `browser_run_code`
4. Verify by navigating to the authenticated page

---

## Step 1: Ask the User to Export Cookies

Use AskUserQuestion to present export options:

**Option A: Browser DevTools (works everywhere)**

Tell the user:
> Open your browser's DevTools (F12 or Cmd+Opt+I), go to **Application** tab > **Cookies** in the left sidebar. Select the domain you need (e.g., `https://your-app.com`). You'll see a table of cookies — right-click the table and select "Copy all" or manually note the cookie names and values.

Provide this format for the user to paste:

```json
[
  {
    "name": "session_id",
    "value": "abc123...",
    "domain": ".your-app.com",
    "path": "/",
    "httpOnly": true,
    "secure": true,
    "sameSite": "Lax"
  }
]
```

**Option B: Cookie-Editor browser extension (easiest)**

Tell the user:
> Install the **Cookie-Editor** extension ([Chrome](https://chromewebstore.google.com/detail/cookie-editor/hlkenndednhfkekhgcdicdfddnkalmdm), available for all Chromium browsers). Navigate to the page you're logged into, click the extension icon, then click **Export** > **JSON**. Paste the result here.

**Option C: Domain-specific shortcut**

If the user invoked the skill with a domain argument (e.g., `/setup-browser-cookies github.com`), pre-fill the domain and ask them to export only those cookies:
> I need the cookies for `{domain}`. Open DevTools on that site, go to Application > Cookies > `{domain}`, and export them using one of the methods above.

---

## Step 2: Parse and Inject Cookies

Once the user pastes cookie JSON, validate the structure and inject into the Playwright session.

Use `mcp__plugin_playwright_playwright__browser_run_code` to inject:

```javascript
// Parse the cookie data and add to browser context
const cookies = [/* user's pasted cookies */];

// Map to Playwright cookie format
const playwrightCookies = cookies.map(c => ({
  name: c.name,
  value: c.value,
  domain: c.domain,
  path: c.path || '/',
  httpOnly: c.httpOnly ?? false,
  secure: c.secure ?? true,
  sameSite: c.sameSite || 'Lax',
  expires: c.expirationDate ? Math.floor(c.expirationDate) : -1
}));

await context.addCookies(playwrightCookies);
console.log(`Imported ${playwrightCookies.length} cookies`);
```

**Cookie-Editor format mapping:** The Cookie-Editor extension exports with slightly different field names (`expirationDate` instead of `expires`, `storeId`, `id` fields). Handle both formats:
- `expirationDate` -> `expires`
- Strip `storeId`, `id`, `session` fields (Playwright doesn't use them)
- `hostOnly` -> if true, don't add leading dot to domain

**Handle common issues:**
- If cookies are missing `domain`: ask the user which domain these are for
- If the JSON is malformed: show the parsing error and ask the user to re-export
- If `sameSite` is missing or invalid: default to `"Lax"`

---

## Step 3: Verify

After injecting cookies, verify the session is working:

1. Navigate to the authenticated page using `mcp__plugin_playwright_playwright__browser_navigate`
2. Take a snapshot using `mcp__plugin_playwright_playwright__browser_snapshot`
3. Check if the page shows authenticated content (user avatar, dashboard, profile name, etc.) vs. a login redirect

Tell the user the result:
- **Success:** "Cookies imported and verified — you're logged in as [user/email if visible]. Ready for QA testing."
- **Failure:** "The cookies were imported but the page still shows the login screen. This usually means the session has expired. Try logging in again in your browser and re-exporting the cookies."

---

## Notes

- **httpOnly cookies:** DevTools export captures httpOnly cookies. `document.cookie` in the browser console does NOT — always use DevTools or Cookie-Editor extension.
- **Cookie expiry:** Session cookies (no expiry) will persist for the duration of the Playwright session. Cookies with past expiry dates will be ignored.
- **Multiple domains:** If the app uses cookies across multiple domains (e.g., auth on `accounts.example.com` and app on `app.example.com`), the user needs to export from each domain separately.
- **Supported browsers:** Chrome, Arc, Brave, Edge — any Chromium-based browser works with the same DevTools export flow. Firefox uses a different DevTools layout but the Cookie-Editor extension works the same way.
- **Privacy:** Cookie values are only used in the current Playwright session and are not persisted to disk or logged.
