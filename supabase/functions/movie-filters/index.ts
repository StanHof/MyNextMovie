// Turns a sentence ("something light with Keanu from the 90s") into movie filters.
// The OpenRouter key lives only here, as a secret of the function. The function answers
// only signed in users, at most `dailyLimit` times a day for each account.
// The model never names movies: TMDB finds them, the app asks TMDB.
import { clientOfSignedInUser, errorResponse, jsonResponse } from "../_shared/auth.ts";

const dailyLimit = 50;
const maxWishLength = 200;
const maxAnswerTokens = 300;
const modelTimeoutMs = 15_000;
const openRouterURL = "https://openrouter.ai/api/v1/chat/completions";
const defaultModel = "nvidia/nemotron-3.5-super-vl:free";

// Keep the same text as `localModelInstructions()` in the app (Services/LocalModel.swift).
const genres: [number, string][] = [
  [28, "Action"],
  [12, "Adventure"],
  [16, "Animation"],
  [35, "Comedy"],
  [80, "Crime"],
  [99, "Documentary"],
  [18, "Drama"],
  [10751, "Family"],
  [14, "Fantasy"],
  [36, "History"],
  [27, "Horror"],
  [10402, "Music"],
  [9648, "Mystery"],
  [10749, "Romance"],
  [878, "Science Fiction"],
  [10770, "TV Movie"],
  [53, "Thriller"],
  [10752, "War"],
  [37, "Western"],
];

const instructions = `You turn a movie wish into search filters for TMDB. The wish can be in any language.
Answer only with JSON that follows the schema. Never name movies the wish does not name.

Fields:
- genreIds: ids from the genre list below, at most 3. Light, funny or feel-good means Comedy.
- fromYear, toYear: release years. 0 means no limit. "from the 90s" means fromYear 1990 and toYear 1999. Use 0 when the wish says nothing about years.
- people: names of actors or directors, in English spelling, at most 3.
- keywords: short English topics such as "time travel", at most 3. Only topics the wish asks for.
- title: only when the wish names one specific movie. Otherwise an empty string.

Leave a field empty ([], 0 or "") when the wish says nothing about it.

Genres:
${genres.map(([id, name]) => `${id} ${name}`).join("\n")}`;

// Keep the same schema as `movieFiltersSchema` in the app.
const filtersSchema = {
  type: "object",
  properties: {
    genreIds: { type: "array", items: { type: "integer" } },
    fromYear: { type: "integer" },
    toYear: { type: "integer" },
    people: { type: "array", items: { type: "string" } },
    keywords: { type: "array", items: { type: "string" } },
    title: { type: "string" },
  },
  required: ["genreIds", "fromYear", "toYear", "people", "keywords", "title"],
  additionalProperties: false,
};

Deno.serve(async (request: Request): Promise<Response> => {
  if (request.method !== "POST") {
    return errorResponse("Use POST.", 405);
  }
  const client = await clientOfSignedInUser(request);
  if (!client) {
    return errorResponse("Sign in to use the AI search.", 401);
  }

  const wish = await readWish(request);
  if (!wish) {
    return errorResponse(
      `Send {"wish": "..."} with up to ${maxWishLength} characters.`,
      400,
    );
  }

  const apiKey = Deno.env.get("OPENROUTER_API_KEY");
  if (!apiKey) {
    return errorResponse("The AI search is not set up: missing OPENROUTER_API_KEY.", 500);
  }

  // Count the question before asking the model, so a failing model does not
  // let anybody ask without limit.
  const since = new Date(Date.now() - 24 * 60 * 60 * 1000).toISOString();
  const { count, error: countError } = await client
    .from("ai_requests")
    .select("id", { count: "exact", head: true })
    .gte("created_at", since);
  if (countError) {
    return errorResponse("Could not check the daily limit.", 500);
  }
  if ((count ?? 0) >= dailyLimit) {
    return errorResponse(
      `You used all ${dailyLimit} AI searches of today. Try again tomorrow.`,
      429,
    );
  }
  const { error: insertError } = await client.from("ai_requests").insert({ wish });
  if (insertError) {
    return errorResponse("Could not save the question.", 500);
  }

  return await askModel(wish, apiKey);
});

async function readWish(request: Request): Promise<string> {
  try {
    const body = await request.json();
    const wish = typeof body?.wish === "string" ? body.wish.trim() : "";
    return wish.length <= maxWishLength ? wish : "";
  } catch {
    return "";
  }
}

async function askModel(wish: string, apiKey: string): Promise<Response> {
  let answer: Response;
  try {
    answer = await fetch(openRouterURL, {
      method: "POST",
      headers: {
        "Authorization": `Bearer ${apiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        model: Deno.env.get("OPENROUTER_MODEL") ?? defaultModel,
        temperature: 0,
        max_tokens: maxAnswerTokens,
        messages: [
          { role: "system", content: instructions },
          { role: "user", content: wish },
        ],
        response_format: {
          type: "json_schema",
          json_schema: { name: "movie_filters", strict: true, schema: filtersSchema },
        },
      }),
      signal: AbortSignal.timeout(modelTimeoutMs),
    });
  } catch (error) {
    const tookTooLong = error instanceof DOMException && error.name === "TimeoutError";
    return errorResponse(
      tookTooLong
        ? "The AI model took too long to answer. Try again."
        : "Could not reach the AI model.",
      502,
    );
  }

  if (!answer.ok) {
    const details = await answer.text();
    console.error("OpenRouter answered", answer.status, details);
    return errorResponse(
      `The AI model answered with status ${answer.status}. Try again later.`,
      502,
    );
  }

  try {
    const completion = await answer.json();
    const filters = JSON.parse(completion.choices[0].message.content);
    return jsonResponse(filters);
  } catch {
    return errorResponse("The AI model did not answer with filters.", 502);
  }
}
