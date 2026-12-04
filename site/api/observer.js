import { handle } from "../lib/observer.js";

export async function GET(request) {
  return handle(new Request(new URL("/api/observer", request.url), request));
}
