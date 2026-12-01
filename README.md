# BuilderWall

**BuilderWall** is a full-stack real-time-ready community shoutout board built on **AWS Amplify Gen 3**, **Managed Better Auth**, **PostgREST**, and **PostgreSQL 17 Row-Level Security (RLS)** with **Next.js 16** and **Tailwind CSS v4**.

It is designed both as a deployable cloud app and an interactive showcase for testing database-enforced authorization directly from the browser.

---

## Services & Tech Stack

| Layer | Service / Package | Purpose |
| :--- | :--- | :--- |
| **Cloud Hosting & Backend** | **AWS Amplify Gen 3** (`amplify.jsonc`, `@aws-amplifygen3/adapter-nextjs`) | Zero-config SSR/static hosting, managed preview & production environments, and automatic backend env injection (`AMPLIFY_BACKEND_URL`, `AMPLIFY_BACKEND_PUBLISHABLE_KEY`). |
| **Authentication** | **Managed Better Auth** (`@aws-amplifygen3/auth-js`) | Email & password sign-up, sign-in, session management, and short-lived bearer JWT minting for database requests. |
| **Database & Security** | **PostgreSQL 17 + RLS** (`migrations/`) | Relational storage in `public.shoutouts` protected by Row-Level Security policies, column-level `GRANT`s, `CHECK` constraints, and a `SECURITY DEFINER` `BEFORE INSERT` identity trigger. |
| **Data API** | **PostgREST** (`@aws-amplifygen3/postgrest-js`) | Auto-generated RESTful data plane over `public.shoutouts` that executes queries under `anon` or `authenticated` Postgres roles based on the caller's JWT. |
| **Unified Client SDK** | **`@aws-amplifygen3/backend-client-js`** (`lib/backend.ts`) | Single isomorphic client combining Better Auth (`backend().auth`) and PostgREST (`backend().from("shoutouts")`), automatically upgrading from `anon` to `authenticated` upon login. |
| **Frontend** | **Next.js 16.4 (App Router + Turbopack), React 19, Tailwind CSS v4** | Responsive light/dark client UI with form validation, race-condition guards, and live RLS feedback. |
| **Local Dev Stack** | **`aws amplifygen3 local`** (Docker) | Offline-capable local gateway, PostgreSQL 17, Better Auth, Local Console GUI (`:54323`), and Mailpit email catcher (`:8025`) with zero AWS credentials required. |

---

## Key Features

- **Public Read Wall (`anon` + `authenticated`)** — Anyone visiting the page can read the latest 50 shoutouts without signing in, while column-level Postgres privileges (`GRANT SELECT (id, display_name, message, created_at) ... TO anon`) keep internal `owner_id` user IDs private.
- **Managed Better Auth Sign-Up & Sign-In** — Users register with a display name, email, and password (8+ chars) or sign back in with automatic session restoration across reloads.
- **Live PostgreSQL RLS Demonstration** — Every shoutout intentionally renders a **Delete** button for signed-in users so you can attempt to delete another user's post and watch PostgreSQL RLS block it live (`shoutouts_delete_own`).
- **Server-Side Anti-Spoofing Identity Trigger** — A `BEFORE INSERT` trigger (`public.set_shoutout_identity()`) resolves the caller's `name` / `email` directly from `auth."user"` using `auth.uid()`, preventing clients from spoofing another user's `display_name` or `owner_id` via raw PostgREST calls.
- **Database & UI Input Hardening** — Postgres `CHECK` constraints enforce trimmed lengths (`display_name` 1–80 chars, `message` 1–500 chars), backed by `(created_at DESC)` and `(owner_id)` indexes, cleared password state on sign-in/sign-out, and duplicate-submit protection.
- **One-Command AWS Cleanup** — Includes `scripts/cleanup-aws.sh` to completely remove the Amplify Gen 3 app, environments, Postgres databases, CloudWatch log groups, and any leftover IAM roles.

---

## Project Structure

```text
.
├── amplify.jsonc                                  # Amplify Gen 3 build, environments & Better Auth config
├── migrations/
│   └── 20261201173601_create_shoutouts.sql        # Schema, indexes, identity trigger, RLS policies & grants
├── lib/
│   └── backend.ts                                 # Singleton @aws-amplifygen3/backend-client-js initializer
├── app/
│   ├── layout.tsx                                 # Root layout & Geist fonts
│   ├── globals.css                                # Tailwind CSS v4 theme (light & dark mode)
│   └── page.tsx                                   # BuilderWall UI (auth, posting & live RLS delete test)
├── next.config.ts                                 # Exposes AMPLIFY_BACKEND_* env vars & Turbopack CSS config
└── scripts/
    └── cleanup-aws.sh                             # Full AWS account resource cleanup script
```

---

## Running Locally

### Prerequisites
- **Node.js** `>= 22.12.0` and `npm`
- **Docker** running locally (used by `aws amplifygen3 local`)
- **AWS CLI v2** with the `amplifygen3` plugin installed

### Start the Local Full-Stack Environment

1. Install dependencies:
   ```bash
   npm install
   ```

2. Start the local backend (Postgres, PostgREST, Better Auth) and Next.js dev server together:
   ```bash
   aws amplifygen3 local run
   ```
   > **Note:** Use `aws amplifygen3 local run` rather than `npm run dev` alone so `AMPLIFY_BACKEND_URL` and `AMPLIFY_BACKEND_PUBLISHABLE_KEY` are automatically injected.

3. If you edit SQL files in `migrations/` after running locally, replay all migrations cleanly with:
   ```bash
   aws amplifygen3 local reset
   ```

### Local Endpoints
- **BuilderWall App:** [http://localhost:3000](http://localhost:3000)
- **Local Console GUI (DB & Auth Inspector):** [http://localhost:54323](http://localhost:54323)
- **Mailpit (Local Auth Email Catcher):** [http://localhost:8025](http://localhost:8025)

Useful local lifecycle commands:
```bash
aws amplifygen3 local status    # Inspect running local services
aws amplifygen3 local logs      # Tail local backend gateway/auth/DB logs
aws amplifygen3 local stop      # Stop containers and keep local DB data
aws amplifygen3 local destroy   # Stop containers and wipe local DB data
```

---

## How to Test Features & Security Policies

### 1. Test Public Anonymous Access (`anon` Role)
1. Open [http://localhost:3000](http://localhost:3000) while **signed out**.
2. Observe that **Live Shoutouts** loads publicly (`shoutouts_select_all`), while the post form and **Delete** buttons are hidden.
3. Open Browser DevTools → **Network** and inspect the `GET /rest/v1/shoutouts` response: only `id`, `display_name`, `message`, and `created_at` are returned—`owner_id` is never exposed to anonymous visitors.

### 2. Test Better Auth Sign-Up, Session Persistence & Posting
1. In your main browser window, enter:
   - **Display name:** `Alice`
   - **Email:** `usera@example.com`
   - **Password:** `password123`
2. Click **Sign Up**. You will see `Signed up and logged in!` and `Signed in as usera@example.com`.
3. Refresh the page—your Better Auth session persists automatically via `backend().auth.getSession()`.
4. Type a message in `Drop a builder shoutout...` and click **Post**. Your shoutout appears immediately under the display name **Alice**.

### 3. Test PostgreSQL Row-Level Security (RLS) Live
1. Open a **Private / Incognito** browser window at [http://localhost:3000](http://localhost:3000).
2. Sign up as a second user:
   - **Display name:** `Bob`
   - **Email:** `userb@example.com`
   - **Password:** `password123`
3. Post a shoutout as **Bob** so both Alice's and Bob's shoutouts are visible.
4. While signed in as **Bob**, click **Delete** on **Alice's** shoutout:
   - PostgreSQL RLS (`shoutouts_delete_own`: `USING ((select auth.uid()) = owner_id)`) filters out Alice's row from the `DELETE`, and the UI displays:
     > `Blocked by Postgres RLS: you can only delete your own shoutouts!`
   - Alice's shoutout remains intact.
5. Now click **Delete** on **Bob's** own shoutout:
   - RLS permits the delete, displaying `Shoutout deleted.`, and removes Bob's post from the wall.

### 4. Test Server-Side Identity Enforcement (Anti-Spoofing Trigger)
Even if an authenticated user calls the PostgREST API directly from DevTools attempting to forge `display_name` or `owner_id`, the `public.set_shoutout_identity()` `BEFORE INSERT` trigger overrides `owner_id` with `auth.uid()` and resolves `display_name` from `auth."user"`. You can verify in the UI or database that every inserted row always carries the authenticated user's true Better Auth profile name/email.

### 5. Inspect Tables & Auth Users in the Local Console
1. Open [http://localhost:54323](http://localhost:54323) (or the Local Console URL printed in your terminal).
2. Browse `public.shoutouts` to inspect rows, RLS policies, and timestamps, and inspect `auth.user` to view registered Better Auth accounts.

---

## Deploying to AWS

1. Register the Amplify Gen 3 cloud app (creates `preview` and `production` environments and IAM roles):
   ```bash
   aws amplifygen3 create --name builderwall
   ```

2. Deploy to the default `preview` environment:
   ```bash
   aws amplifygen3 deploy
   ```

3. Deploy to `production` when ready:
   ```bash
   aws amplifygen3 deploy -e production
   ```

You can repeat all 4 browser tests above directly against the deployed `https://preview...` or `https://production...` URL printed by `deploy`.

---

## Cleaning Up AWS Resources

To tear down **everything** created in your AWS account (the Amplify Gen 3 app, all environments, deployments, backend PostgreSQL databases, Better Auth users, `/aws/amplifygen3/builderwall/` CloudWatch Log Groups, and any leftover app IAM roles):

```bash
# Preview what will be deleted without making changes
./scripts/cleanup-aws.sh --dry-run

# Run interactive cleanup (prompts you to type the app name)
./scripts/cleanup-aws.sh

# Non-interactive cleanup with explicit region/profile
./scripts/cleanup-aws.sh --region us-west-2 --profile default --yes
```
