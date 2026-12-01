"use client";

import { useEffect, useState } from "react";
import { backend } from "@/lib/backend";

type Shoutout = {
  id: number;
  display_name: string;
  message: string;
  created_at: string;
};

const MAX_SHOUTOUTS = 50;
const MAX_NAME_LENGTH = 80;
const MAX_MESSAGE_LENGTH = 500;

function formatError(err: unknown): string {
  if (err instanceof Error) return err.message;
  return String(err);
}

export default function BuilderWall() {
  const [user, setUser] = useState<{
    id: string;
    email?: string;
    name?: string;
  } | null>(null);
  const [shoutouts, setShoutouts] = useState<Shoutout[]>([]);
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [name, setName] = useState("");
  const [message, setMessage] = useState("");
  const [status, setStatus] = useState("");
  const [busy, setBusy] = useState(false);

  async function loadShoutouts(): Promise<Shoutout[]> {
    const { data, error } = await backend()
      .from("shoutouts")
      .select("id, display_name, message, created_at")
      .order("created_at", { ascending: false })
      .limit(MAX_SHOUTOUTS);

    if (error) {
      setStatus(`Load error: ${error.message}`);
      return [];
    }

    const rows = (data as Shoutout[]) ?? [];
    setShoutouts(rows);
    return rows;
  }

  async function refreshSession() {
    const { data, error } = await backend().auth.getSession();
    if (error) {
      setUser(null);
      return;
    }
    setUser(data?.session?.user ?? null);
  }

  useEffect(() => {
    let cancelled = false;

    async function init() {
      try {
        const [{ data: sessionData }, { data: shoutoutData, error }] =
          await Promise.all([
            backend().auth.getSession(),
            backend()
              .from("shoutouts")
              .select("id, display_name, message, created_at")
              .order("created_at", { ascending: false })
              .limit(MAX_SHOUTOUTS),
          ]);

        if (cancelled) return;
        setUser(sessionData?.session?.user ?? null);
        if (error) setStatus(`Load error: ${error.message}`);
        else setShoutouts((shoutoutData as Shoutout[]) ?? []);
      } catch (err) {
        if (!cancelled) setStatus(`Initialization error: ${formatError(err)}`);
      }
    }

    void init();
    return () => {
      cancelled = true;
    };
  }, []);

  async function handleSignUp() {
    if (busy) return;
    const trimmedEmail = email.trim();
    const trimmedName = name.trim();

    if (!trimmedEmail || !trimmedEmail.includes("@")) {
      return setStatus("Please enter a valid email address.");
    }
    if (password.length < 8) {
      return setStatus("Password must be at least 8 characters.");
    }

    setBusy(true);
    setStatus("");
    try {
      const fallbackName = trimmedEmail.split("@")[0] || "Builder";
      const { error } = await backend().auth.signUp.email({
        email: trimmedEmail,
        password,
        name: (trimmedName || fallbackName).slice(0, MAX_NAME_LENGTH),
      });
      if (error) {
        return setStatus(`Sign-up failed: ${error.message ?? error.code}`);
      }
      setPassword("");
      await refreshSession();
      await loadShoutouts();
      setStatus("Signed up and logged in!");
    } catch (err) {
      setStatus(`Sign-up error: ${formatError(err)}`);
    } finally {
      setBusy(false);
    }
  }

  async function handleSignIn(e?: React.FormEvent) {
    e?.preventDefault();
    if (busy) return;
    const trimmedEmail = email.trim();

    if (!trimmedEmail || !password) {
      return setStatus("Please enter your email and password.");
    }

    setBusy(true);
    setStatus("");
    try {
      const { error } = await backend().auth.signIn.email({
        email: trimmedEmail,
        password,
      });
      if (error) {
        return setStatus(`Sign-in failed: ${error.message ?? error.code}`);
      }
      setPassword("");
      await refreshSession();
      await loadShoutouts();
      setStatus("Signed in!");
    } catch (err) {
      setStatus(`Sign-in error: ${formatError(err)}`);
    } finally {
      setBusy(false);
    }
  }

  async function handleSignOut() {
    if (busy) return;
    setBusy(true);
    setStatus("");
    try {
      const { error } = await backend().auth.signOut();
      if (error) {
        return setStatus(`Sign-out failed: ${error.message ?? error.code}`);
      }
      setUser(null);
      setPassword("");
      setMessage("");
      setStatus("Signed out.");
    } catch (err) {
      setStatus(`Sign-out error: ${formatError(err)}`);
    } finally {
      setBusy(false);
    }
  }

  async function handlePost(e: React.FormEvent) {
    e.preventDefault();
    const trimmedMessage = message.trim();
    if (busy || !trimmedMessage || !user) return;
    if (trimmedMessage.length > MAX_MESSAGE_LENGTH) {
      return setStatus(
        `Shoutout must be ${MAX_MESSAGE_LENGTH} characters or fewer.`
      );
    }

    setBusy(true);
    setStatus("");
    try {
      const { error } = await backend().from("shoutouts").insert({
        message: trimmedMessage,
      });
      if (error) return setStatus(`Post failed: ${error.message}`);
      setMessage("");
      await loadShoutouts();
    } catch (err) {
      setStatus(`Post error: ${formatError(err)}`);
    } finally {
      setBusy(false);
    }
  }

  async function handleDelete(id: number) {
    if (busy) return;
    setBusy(true);
    setStatus("");
    try {
      const { data, error } = await backend()
        .from("shoutouts")
        .delete()
        .eq("id", id)
        .select("id");

      if (error) return setStatus(`Delete error: ${error.message}`);

      const refreshed = await loadShoutouts();
      if (!data || data.length === 0) {
        const stillExists = refreshed.some((s) => s.id === id);
        return setStatus(
          stillExists
            ? "Blocked by Postgres RLS: you can only delete your own shoutouts!"
            : "Shoutout was already removed."
        );
      }

      setStatus("Shoutout deleted.");
    } catch (err) {
      setStatus(`Delete error: ${formatError(err)}`);
    } finally {
      setBusy(false);
    }
  }

  return (
    <main className="mx-auto max-w-2xl p-8 font-sans">
      <h1 className="text-3xl font-bold mb-2">BuilderWall</h1>
      <p className="text-sm text-gray-500 dark:text-gray-400 mb-6">
        AWS Amplify Gen 3 · PostgreSQL 17 RLS · PostgREST · Managed Better Auth
      </p>

      {status && (
        <div
          role="status"
          className="mb-4 rounded border border-amber-400 bg-amber-50 dark:bg-amber-950/50 p-3 text-sm text-amber-900 dark:text-amber-200"
        >
          {status}
        </div>
      )}

      {!user ? (
        <form
          onSubmit={handleSignIn}
          className="mb-8 rounded-lg border border-gray-200 dark:border-zinc-800 p-4 space-y-3"
        >
          <h2 className="font-semibold">Sign Up or Sign In (Better Auth)</h2>
          <input
            className="w-full rounded border border-gray-300 dark:border-zinc-700 bg-transparent p-2 text-sm"
            placeholder="Display name (for sign up)"
            maxLength={MAX_NAME_LENGTH}
            autoComplete="name"
            value={name}
            onChange={(e) => setName(e.target.value)}
          />
          <input
            className="w-full rounded border border-gray-300 dark:border-zinc-700 bg-transparent p-2 text-sm"
            type="email"
            required
            autoComplete="email"
            placeholder="Email (e.g. usera@example.com)"
            value={email}
            onChange={(e) => setEmail(e.target.value)}
          />
          <input
            className="w-full rounded border border-gray-300 dark:border-zinc-700 bg-transparent p-2 text-sm"
            type="password"
            required
            minLength={8}
            autoComplete="current-password"
            placeholder="Password (8+ chars)"
            value={password}
            onChange={(e) => setPassword(e.target.value)}
          />
          <div className="flex gap-2">
            <button
              type="button"
              disabled={busy}
              onClick={handleSignUp}
              className="rounded bg-zinc-900 dark:bg-zinc-100 px-4 py-2 text-sm font-medium text-white dark:text-zinc-900 disabled:opacity-50"
            >
              Sign Up
            </button>
            <button
              type="submit"
              disabled={busy}
              className="rounded border border-gray-300 dark:border-zinc-700 px-4 py-2 text-sm disabled:opacity-50"
            >
              Sign In
            </button>
          </div>
        </form>
      ) : (
        <section className="mb-8 rounded-lg border border-gray-200 dark:border-zinc-800 p-4 space-y-3">
          <div className="flex items-center justify-between">
            <span className="text-sm">
              Signed in as <strong>{user.email ?? user.name ?? user.id}</strong>
            </span>
            <button
              type="button"
              disabled={busy}
              onClick={handleSignOut}
              className="text-xs underline disabled:opacity-50"
            >
              Sign Out
            </button>
          </div>
          <form onSubmit={handlePost} className="flex gap-2">
            <input
              className="flex-1 rounded border border-gray-300 dark:border-zinc-700 bg-transparent p-2 text-sm"
              placeholder="Drop a builder shoutout..."
              maxLength={MAX_MESSAGE_LENGTH}
              value={message}
              onChange={(e) => setMessage(e.target.value)}
            />
            <button
              type="submit"
              disabled={busy || !message.trim()}
              className="rounded bg-orange-500 px-4 py-2 text-sm font-medium text-white disabled:opacity-50"
            >
              Post
            </button>
          </form>
        </section>
      )}

      <section className="space-y-3">
        <h2 className="font-semibold">Live Shoutouts ({shoutouts.length})</h2>
        {shoutouts.map((s) => (
          <div
            key={s.id}
            className="flex items-start justify-between gap-4 rounded-lg border border-gray-200 dark:border-zinc-800 p-3"
          >
            <div className="min-w-0 break-words">
              <p className="text-sm font-semibold">{s.display_name}</p>
              <p className="text-sm mt-1 whitespace-pre-wrap">{s.message}</p>
            </div>
            {user && (
              <button
                type="button"
                disabled={busy}
                onClick={() => handleDelete(s.id)}
                className="shrink-0 rounded border border-red-300 dark:border-red-800 px-2 py-1 text-xs text-red-600 dark:text-red-400 hover:bg-red-50 dark:hover:bg-red-950/40 disabled:opacity-50"
              >
                Delete
              </button>
            )}
          </div>
        ))}
      </section>
    </main>
  );
}
