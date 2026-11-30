// Shared research helper. Runs one turn with Claude's web_search tool and
// returns parsed JSON. No structured-outputs dependency, just "answer in one
// fenced ```json block" plus a strict parser, because this runs unattended
// and a crash should be loud, not silently produce bad output.
import Anthropic from "@anthropic-ai/sdk";

const MODEL = "claude-opus-5";

export function client() {
  if (!process.env.ANTHROPIC_API_KEY) {
    throw new Error(
      "ANTHROPIC_API_KEY is not set. Add it under this repo's " +
      "Settings -> Secrets and variables -> Actions -> New repository secret."
    );
  }
  return new Anthropic();
}

export function extractJson(text) {
  const fences = [...String(text).matchAll(/```(?:json)?\s*([\s\S]*?)```/gi)].map((m) => m[1]);
  const candidates = [...fences.reverse(), text];
  let lastErr;
  for (const raw of candidates) {
    for (const attempt of [raw.trim(), raw.slice(raw.indexOf("{"), raw.lastIndexOf("}") + 1)]) {
      try {
        if (attempt) return JSON.parse(attempt);
      } catch (e) {
        lastErr = e;
      }
    }
  }
  throw lastErr || new Error("no JSON found in the answer");
}

// One repair attempt, with no web search: the research is already done and paid for,
// so a stray quote or comma should not throw the whole day away. It may only fix the
// syntax. If it still does not parse, the run fails loudly as before.
async function repairJson(anthropic, text, err) {
  const response = await anthropic.messages.create({
    model: MODEL,
    max_tokens: 16000,
    system: "You fix JSON syntax. You never change, add or remove any content.",
    messages: [
      {
        role: "user",
        content:
          "This was meant to be one valid JSON object but it does not parse (" + String(err && err.message) + "). " +
          "Return the same object as valid JSON in one ```json block. Fix only the syntax " +
          "(quotes, commas, escaping). Do not change any wording, value, fact or URL.\n\n" + text,
      },
    ],
  });
  const fixed = response.content.filter((b) => b.type === "text").map((b) => b.text).join("\n");
  return extractJson(fixed);
}

// Runs a research turn with web_search enabled, resuming through pause_turn
// if the model needs more than one round of searching, and returns the
// parsed JSON from its final answer. Throws rather than guessing if the
// final text isn't valid JSON.
export async function research({ system, prompt, allowedDomains, maxUses = 10 }) {
  const anthropic = client();
  const tools = [
    {
      type: "web_search_20260209",
      name: "web_search",
      max_uses: maxUses,
      ...(allowedDomains ? { allowed_domains: allowedDomains } : {}),
    },
  ];

  let messages = [{ role: "user", content: prompt }];
  let response;
  for (let i = 0; i < 8; i++) {
    response = await anthropic.messages.create({
      model: MODEL,
      max_tokens: 16000,
      system,
      tools,
      messages,
    });
    if (response.stop_reason === "pause_turn") {
      messages.push({ role: "assistant", content: response.content });
      continue;
    }
    break;
  }

  const text = response.content
    .filter((b) => b.type === "text")
    .map((b) => b.text)
    .join("\n");

  try {
    return extractJson(text);
  } catch (err) {
    console.warn("The answer was not valid JSON (" + err.message + "). Trying one syntax repair.");
    return repairJson(anthropic, text, err);
  }
}
