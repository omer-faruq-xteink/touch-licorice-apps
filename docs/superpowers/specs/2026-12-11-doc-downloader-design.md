# Doc. Downloader — design

2026-12-11. A general-purpose InkApp that downloads files from shared cloud links onto the
reader. It starts with Yandex Disk public links; other services (Dropbox and the like) come later
through the same link format. The user's reader runs firmware 26120701 / 26120902 (API 2.41).
API reference: `docs/xtapp-api/API-REFERENCE.md` (sections 14, 25, 29).

## Why
The user keeps documents in shared Yandex Disk folders and wants to find a file and save it to
the reader without a computer. The user's own Book Searcher project (Studio, private) served as an
example of the flow (search, pick, save into a public folder), not as a model for the look: the
interface may differ and should be lighter and more modern.

## Goals
- Several links, each with a title, kept in a text file the user can edit on a computer, and
  added or removed from inside the app.
- Search file names across a whole link, and browse its folders.
- A tapped file downloads straight into the folder the user chose.
- Works for big shares (the test link has 4,606 files in 27 listing pages) and big files (up to
  about 50 MB in the test link).

## Non-goals and anti-goals
- No built-in links, catalogs or book sources: the app only opens links the user adds.
- No search inside file contents (Yandex offers none for public links).
- No upload, sync, deleting on the server, or account sign-in.
- Not a book finder: nothing in the app, its store text or its README points at book archives.

## Approaches
- **A. List the whole link once, search and browse offline (chosen).** On first open of a link the
  app pages through its folder tree and stores the list on the card. Search and browsing are then
  instant and need no network. A Refresh button relists. Cost: the first opening of a large link
  waits (about 27 requests for 4,606 files); new files appear only after a refresh.
- B. Browse live, search only the open folder: no wait, but no search across the link and a
  network trip per folder.
- C. Browse live while listing in the background: the reader allows one request at a time, so the
  two slow each other down; the most complex.
- The user did not object to A, so A is the plan; the user can still switch.

## Links file
`AppFiles/<app_id>/links.txt`, UTF-8, one link per line:

```
# service = Title | link
yandex = Meeting notes | https://disk.yandex.com.tr/d/XXXX
yandex = Course | https://yadi.sk/d/YYYY
```

- `service =` names the service; only `yandex` works now. A line with another service is kept and
  shown as "not supported yet". A line without `service =` is still read when the link's host
  says which service it is (`disk.yandex.*`, `yadi.sk`).
- Also accepted, as the user first wrote it: several entries on one line separated by commas, and
  `@` instead of `|` between title and link.
- `#` starts a comment. Unreadable lines are kept and listed as errors with their line number.
- The app writes the file back when links are added or removed in the app, keeping comments and
  lines it did not touch.

## Screens
- **Links** (start): the user first picks the service, then one of its titles. A row of service
  tabs on top (only `Yandex` now; a service appears once a link uses it, unsupported ones greyed),
  below it one row per title of the selected service with its file count (once listed), a
  Settings button and **Add link**. The last service and title used are remembered. Long press a
  row: Refresh, Remove.
- **Add link**: service (picked from the list, Yandex now), title and link through the system
  keyboard (`ctx.input:text`); the link is checked with one listing request before it is saved.
- **Link** (a link opened): a search box on top, then the current folder's subfolders and files
  (name, size); a back arrow goes up a folder. Typing searches the whole link: matching files with
  their folder shown under the name. Refresh in the header.
- **Settings**: save to `Downloads` / `Documents` / `Public`; put files in a subfolder named after
  the link title (on by default).
- **Download**: a progress line on the file's row (percent for big files); afterwards "Saved to
  Downloads/Course/notes.epub" and, for epub/txt, **Open** when the reader can open it.
- Look: one list, large tap rows, a search box at the top, no boxes-in-boxes; keys work too.

## How it works
- **Listing:** `GET https://cloud-api.yandex.net/v1/disk/public/resources?public_key=<link>&path=<dir>&limit=200&offset=<n>&fields=...`
  (only name, type, size, path, total), paging each folder until `total`. One request at a time,
  sliced so no callback exceeds its limit. A 200-item page was at most about 35 KB, well under the
  131072-byte response limit.
- **Stored list:** one text file per link in the app folder (path, size per line), written in
  pieces of at most 262144 bytes. Search streams it in 64 KB reads, so the whole list never has to
  sit in memory; folder views are built the same way.
- **Download:** `GET .../public/resources/download?public_key=<link>&path=<file>` returns `href`.
  The app requests `href` itself and follows `Location` on a 3xx (the reader does not follow
  redirects). Files up to 8 MB use `save = { to = "files" }` into a temporary app file, then are
  copied into the chosen public folder (64 KB reads, appends) and the temporary file removed.
  Bigger files are fetched in 8 MB parts with a `Range` header, each part saved and appended the
  same way.
- Name clashes in the target folder: add ` (2)`, ` (3)`. Illegal characters in names are replaced
  (section 29 rules). Paths longer than the 255-byte limit are shortened.
- Errors in plain words: no Wi-Fi, link removed or private, file too big for the card, and so on.

### Cover previews
- Yandex returns a `preview` URL per file when asked (`preview_size=S`): a small JPEG (about 7 KB)
  for most epubs (5 of 6 in a sample folder), also for PDFs and images. It loads without a key.
- Rows show a small cover on the left when there is one, otherwise a file-type icon. The text
  list is drawn first and never waits; covers of the visible rows load one by one afterwards
  (one request each) and are drawn in gray (`ctx.image:decode`). At most 8 runtime images and
  512 KB exist at once, so only the visible page holds covers.
- Fetched cover JPEGs are cached in the app folder per link, so paging back or searching again
  shows them without the network; the cache is cleared with the link's list.
- Folder view: one listing request for the folder also gives fresh preview URLs. Search results
  span folders: a result's cover needs one metadata request for that file first (unless the stored
  preview URL still works; whether Yandex preview URLs expire is checked by the builder).
- Settings: **Covers in lists** with three choices (the user asked for search to be a setting):
  **Off**, **Folders only** (default: a folder's listing already brings the cover links, so it
  costs one request per cover) and **Folders and search** (search results may need a second
  request per cover). The file page's large cover does not depend on this setting.
- **File page (the user asked for this):** tapping a file opens its page instead of downloading
  at once: a large cover fetched online at that moment (a bigger `preview_size`, kept under the
  131072-byte response limit and the decode limits), the name, size, folder and type, and a
  **Download** button. Back returns to the list at the same place. The small arrow at the end of a
  row still downloads straight away. Without a preview the page shows the type icon and the
  details only. The large cover is not cached.

### Decided after the builder check (the designer's calls; the user can change them)
- **Downloads while browsing:** tapped files go into a queue and download one after another;
  browsing and search stay usable (they need no network). A Refresh waits for the queue. Leaving
  the app cancels the running download and removes its temporary file; for a file over 8 MB the
  finished parts stay, so tapping it again continues from the next part. Sleep and a Wi-Fi drop
  give an error on that row and a Retry.
- **Link types:** folder links (`/d/`, also a link to a sub-folder) and single-file links (`/i/`,
  listed as one file). The link goes URL-encoded as `public_key`.
- **Search:** words match anywhere in the file name, case- and accent-insensitive, with the fold
  module Contacts already uses (`apps/offlinemap/src/fold.lua`): Turkish İ/ı/ş/ğ fold, and Cyrillic
  upper case is folded too (add it to the module if missing). Whether the reader's fonts draw
  Cyrillic names is checked on the reader.
- **Refresh:** the new list is written next to the old one and replaces it only when complete, so
  a failed relist (Wi-Fi, rate limit) keeps the old list. Removing a link, or a link gone from
  `links.txt`, deletes its stored list.
- **Folders:** `Downloads`, `Documents` and `Public` allow subfolders (section 29), so
  "Downloads/Course/notes.epub" is the real path on the card.
- **Sample link:** kept in an untracked local file next to the tests (gitignored); the committed
  fixtures are small made-up listings with the same shape (paging, nested folders, long and
  non-ASCII names).

## Package
- App id `docdownloader`, display name "Doc. Downloader", in `apps/docdownloader/` like our other
  apps. Manifest `"api": "2.41"`, permissions `net`, `folders` (and `reader` if Open needs it).
- Tests with the harness like our other apps, using saved API answers as fixtures.

## Testing with the sample link
The sample link the user gave is used **only** to check listing, paging and search against a real
share. Nothing is downloaded from it, and the link does not go into the repo (fixtures are
anonymized). Downloads are tested with a link holding the user's own or freely shareable files.

## Addendum 2026-12-11: Google Drive

Checked with the user's shared folder (5 Gutenberg epubs):
- **Listing without a key:** `https://drive.google.com/embeddedfolderview?id=<folder id>` answers a
  small HTML page (5 KB for 5 files, about 1 KB per entry): each entry has the file or folder id
  (`entry-<id>`), its name, and a link to `/file/d/<id>/` or `/drive/folders/<id>`. **No sizes.**
  Large folders could pass the 131072-byte answer limit, so the page is saved to an app file
  (`save`, up to 8 MB) and read in 64 KB pieces.
- **Download:** `https://drive.usercontent.google.com/download?id=<id>&export=download` answers 206
  to a `Range` request, with `Content-Range: bytes a-b/<total>`, so files come in 8 MB parts like
  Yandex and the total size is learned from the first part. Files over about 100 MB get Drive's
  "can't scan for viruses" page instead (HTML): shown as an error for now.
- **Covers:** `drive.google.com/thumbnail?id=<id>&sz=w<px>` redirects to lh3.googleusercontent.com;
  epubs have none (404), PDFs and pictures do. The redirect is followed by the app.

Design:
- Links: `gdrive = Title | https://drive.google.com/drive/folders/<id>` (folder) or
  `.../file/d/<id>/...` (one file); the host `drive.google.com` also tells the service. A "Google
  Drive" tab joins "Yandex".
- The stored list gains a third column, the item id (`path\tsize\tid`); Yandex lines keep two
  columns. Drive sizes are 0 until a file is downloaded, and rows show no size then.
- Listing, search in the open folder, file types, the file page and the download queue work as for
  Yandex; a service module (`gdrive.lua`) gives the listing, the download address and the cover
  address, and the downloader learns the size from the first part when the list has none.
- Dropbox: folders need an access token for its API; single shared files work with `?dl=1`.
  Left for a later step, after a look at a shared folder page the user offers.

## Addendum 2026-12-11: WebDAV (Koofr, Nextcloud, NAS)

Why: the user keeps files on Koofr; its public links expire, so the app signs in over WebDAV with
the user's own login. Dropbox stays out (token only); OPDS stays out (the reader has its own).

- **Links (the user's format, approved 2026-12-11):** one per line,
  `webdav = Title | https://server/path/ | user;password` (Koofr:
  `https://app.koofr.net/dav/Koofr/<folder>/`, with a Koofr *app password*, never the main one).
  The login part is optional (public servers); it splits at the first `;`, so a password may hold
  `;` but not `|`. `user=NAME | pass=PW` is read too. A Nextcloud/ownCloud share link
  `https://server/s/<token>` (or `/index.php/s/<token>`) is turned into
  `https://server/public.php/webdav/` with the token as user and an empty password.
- **Add link:** the WebDAV service asks for the link, then user and password; the password field
  uses the keyboard's `secret` mode. The app checks the login with one listing request.
- **Privacy:** the login sits in `links.txt` on the card in plain text (the user writes it or the
  app does); it is never drawn on screen, never written to `debug.txt`, and sent only to that
  link's own host as HTTP Basic (`Authorization`, through `ctx.base64`). README says to use an app
  password that can be revoked.
- **Listing:** `PROPFIND` with `Depth: 1` per folder, asking for resourcetype, getcontentlength and
  getlastmodified. The answer is saved to an app file and read in 64 KB pieces (big folders pass the
  131072-byte limit). `href`s are percent-decoded and taken relative to the link's path. Sizes are
  known, so downloads are planned like Yandex ones.
- **Download:** `GET` with the same `Authorization` and `Range` parts of 8 MB; a 3xx to another
  host is followed without the login (signed storage addresses), so the login never leaves its host.
- **Errors:** 401/403 say "Wrong user or password"; 404 "The folder is not there"; 405/501 "This
  server does not speak WebDAV".
- **Covers:** none (plain WebDAV has no thumbnails); rows show the type box.
- **Testing:** a local WsgiDAV server (pip) with a made-up test user, serving the Gutenberg test
  books and a subfolder, read-only; the harness gets a fake server with the same XML. The user tries
  Koofr on the reader with their own app password; the log shows status codes only.

## Left to the builder
- The stored list's exact format, the slicing sizes and the copy chunk sizes.
- Whether **Open** works for a file in a public folder (via the reader's library, `ctx.reader:library`
  plus `ctx.system:open("book")`), checked on the reader; without it, show the path only.
- Whether Yandex's download host answers `Range` requests with 206; if not, files over 8 MB show
  "too big for the reader" instead.
- Icon, wording, and the README section.
