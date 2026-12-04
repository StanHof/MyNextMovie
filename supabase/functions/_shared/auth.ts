// Shared by the functions that answer only signed in users.
import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";

// A JSON answer. The app reads `{"message": "..."}` of an error, see `functionErrorMessage`.
export function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

export function errorResponse(message: string, status: number): Response {
  return jsonResponse({ message }, status);
}

// The Supabase client that acts as the caller: Row Level Security applies to it.
// `null` when the request has no signed in user.
export async function clientOfSignedInUser(
  request: Request,
): Promise<SupabaseClient | null> {
  const authorization = request.headers.get("Authorization");
  if (!authorization) {
    return null;
  }
  const client = createClient(
    Deno.env.get("SUPABASE_URL") ?? "",
    Deno.env.get("SUPABASE_ANON_KEY") ?? "",
    { global: { headers: { Authorization: authorization } } },
  );
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) {
    return null;
  }
  return client;
}
