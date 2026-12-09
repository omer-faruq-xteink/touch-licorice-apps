# Pair by QR code — the bridge for the Readwise app

The Readwise app can pair without typing on the reader: **Settings → Pair by QR
code** shows a QR code, you scan it with your phone, paste your Readwise token
into the page it opens, and the reader picks the token up. This folder holds the
tiny server the page runs on — your laptop, nothing else.

## Run it

```sh
python3 tools/readwise-pairing/bridge.py
```

It prints the line to put on the reader, for example:

```
on the reader's config.txt, over USB: bridge=http://192.168.1.42:8742
```

Then, with the reader in USB mode, add that one line to
`XTApps/readwise/files/config.txt` on the SD card (typed on the laptop, never on
the reader). Open **Settings → Pair by QR code** on the reader: the QR code
appears, and the reader polls the bridge every 5 seconds for up to 10 minutes.

## Steps, in order

1. On the laptop: `python3 tools/readwise-pairing/bridge.py` (keep it running).
2. On the reader, over USB: add `bridge=http://<laptop-ip>:8742` to
   `XTApps/readwise/files/config.txt`.
3. On the reader: **Settings → Pair by QR code**. A QR code and a 6-letter code
   appear.
4. On your phone: scan the QR code. The pairing page opens.
5. On the laptop: paste your token from <https://readwise.io/access_token>
   (log in there first) and submit.
6. On the reader: it checks the token with Readwise, saves it, and shows
   **Paired — token saved**. Back, then open Inbox.

No pairing code, no token, and nothing else needs typing on the reader at any
point. A code that is not used in 10 minutes expires; tap **New code** on the
reader for a fresh one.

## How it works

Two endpoints only:

- `GET /pair?code=ABCDEF` — the pairing page (paste the token).
- `POST /pair?code=ABCDEF` — stores the token for that code.
- `GET /pair/ABCDEF` — polled by the reader: `200 {"token": "..."}` once the
  token is there (and then it is deleted), `404` while waiting, `410` when the
  code expired.

The token is held in memory only, used once, deleted the moment the reader
fetches it, and never written to disk or to the log. The reader validates the
token against Readwise (`GET /api/v2/auth/`, expecting 204) before saving it.

## Options

```sh
python3 tools/readwise-pairing/bridge.py --host 127.0.0.1 --port 8742 --ttl-seconds 600
```

Only the Python standard library is used. `--ttl-seconds` is how long a
submitted token waits for the reader (default 600).

## Security

Plain HTTP on your local network: run it only on a network you trust (your
home Wi-Fi), and do not expose the port to the internet — anyone who can reach
it and guesses a 6-letter code could hand the reader a token, and the reader
would save it after Readwise accepts it. The risk is a wrong token, not a
leaked one: a token pasted here is only ever sent back to the reader that
asked for it, and only while the code is live.

Away from home, the same bridge works behind a tunnel instead of a LAN
address, for example `cloudflared tunnel --url http://localhost:8742`, with
the tunnel's `https://…` address as the `bridge=` line.
