// The only place that reads the token or talks to the server.
const SERVER = "http://127.0.0.1:8080";

chrome.runtime.onMessage.addListener((msg, sender, reply) => {
  call(msg).then(reply, () => reply({ error: "Server not reachable. Is it running?" }));
  return true; // reply comes later
});

async function call({ path, body }) {
  const { token } = await chrome.storage.local.get("token");
  if (!token) return { error: "Add your token in the extension's options." };
  const res = await fetch(SERVER + path, {
    method: "POST",
    headers: {
      Authorization: "Bearer " + token,
      "Idempotency-Key": crypto.randomUUID(),
    },
    body: body || "",
  });
  return res.json();
}
