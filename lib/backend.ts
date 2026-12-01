import { createClient } from "@aws-amplifygen3/backend-client-js";

let client: ReturnType<typeof createClient> | undefined;

export function backend() {
  if (!client) {
    const url = process.env.AMPLIFY_BACKEND_URL;
    const key = process.env.AMPLIFY_BACKEND_PUBLISHABLE_KEY;

    if (!url || !key) {
      throw new Error(
        "Missing AMPLIFY_BACKEND_URL or AMPLIFY_BACKEND_PUBLISHABLE_KEY. Start the app with 'aws amplifygen3 local run' or deploy via 'aws amplifygen3 deploy'."
      );
    }

    client = createClient(url, key);
  }
  return client;
}
