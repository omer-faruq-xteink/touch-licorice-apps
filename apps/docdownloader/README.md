# Doc. Downloader

Files from shared cloud links onto the reader: **Yandex Disk** and **Google Drive** links shared as
"anyone with the link", and **WebDAV** folders (Koofr, Nextcloud, ownCloud, NAS boxes) with your own
login. Dropbox folders would need a Dropbox token, so they are not supported.

## Links

- **In the app:** Add link, pick the service, type a title and the link. The app checks the link
  with one request before it keeps it.
- **On a computer:** put lines in `AppFiles/docdownloader/links.txt` on the card (a copy from the
  Xteink store has its own folder name: Settings shows it):

  ```
  # service = Title | link
  yandex = Course notes | https://disk.yandex.com/d/XXXX
  yandex = One file | https://yadi.sk/i/YYYY
  gdrive = Shared books | https://drive.google.com/drive/folders/ZZZZ
  webdav = Koofr books | https://app.koofr.net/dav/Koofr/Books/ | me@example.com;APP-PASSWORD
  ```

  `Title @ link` and several entries on one line, split by commas, are read too; a line without
  `yandex =` is read when the link is a Yandex Disk one. Lines the app cannot read stay as they are
  and the start screen says which.
- Long press a title: **Refresh** lists it again, **Remove** takes the link and its list off the
  reader (files already downloaded stay).

## Writing links.txt by hand

Links can be typed on a computer instead of on the reader's keyboard:

1. Connect the reader by USB and open the card.
2. Open the folder `AppFiles/docdownloader/` (create it if it is not there yet; a copy installed from
   the Xteink store has its own folder name, shown in the app's Settings).
3. Create or open `links.txt` there in a text editor such as Notepad, and write one link per line.
4. Save it (UTF-8; Windows line ends are fine), eject the reader and open the app.

A complete example:

```
# Doc. Downloader links: service = Title | address
# (lines starting with # are notes; the app skips them)

# Yandex Disk: a folder or file shared as "anyone with the link"
yandex = Course notes | https://disk.yandex.com/d/AbCdEf123456
yandex = One handout | https://yadi.sk/i/XyZ987654321

# Google Drive: a folder or file shared as "anyone with the link"
gdrive = Shared books | https://drive.google.com/drive/folders/1AbCdEfGhIjKlMnOpQrStUvWxYz012345
gdrive = One PDF | https://drive.google.com/file/d/1ZyXwVuTsRqPoNmLkJiHgFeDcBa98765/view

# WebDAV with a login: address | user;password
webdav = Koofr books | https://app.koofr.net/dav/Koofr/Books/ | me@example.com;my-app-password
webdav = Home NAS | https://192.168.1.20:5006/books/ | reader;my-nas-password

# WebDAV without a login, and a Nextcloud share link pasted as it is
webdav = Public folder | https://dav.example.org/public/
webdav = Club library | https://cloud.example.org/s/aBcDeFgHiJkLmNo
```

- The title is what the app shows; use any words except `|`.
- For a Koofr folder, use a Koofr **app password** (Preferences > Password > App passwords), not the
  account password. The login splits at the first `;`, so a password may hold `;` but not `|`.
- Anyone who has the card can read `links.txt`, so keep only app passwords you can revoke there.
- A line the app cannot read is kept as it is, and the start screen tells its line number.

## Listing, search and folders

The first time a link is opened, the app lists the whole share, folder by folder (Yandex sends 200
names per request, so 4,600 files take about 27 requests), and keeps the list on the card with a
small index of where each folder's files are. From then on search and folders work without the
network, and quickly even in big shares: a folder view reads only its own part of the list, and
folders of more than 300 files keep the server's order (smaller ones are sorted by name).

- **Search in a link** finds every word anywhere in a file name, with case and accents ignored
  (Turkish İ/ı, ş, ğ and Cyrillic letters included), in the open folder and its subfolders.
- **Search all links** (the box on the start screen) searches every listed link at once; each result
  shows its link and folder, and its page and arrow use that link.
- A failed Refresh keeps the old list. A list made by an earlier version is listed again the first
  time its link is opened.

## Google Drive

A Drive folder is read through Drive's simple folder view (no key): names and folders, but no
sizes, so Drive rows show a size only after a download. Files come in 8 MB parts like Yandex ones.
Covers exist only for PDFs and pictures (Drive makes none for epubs). Files over about 100 MB get
Drive's "cannot scan for viruses" page instead of the file and show an error. Google Docs, Sheets
and Slides are left out (they are not files to download).

## WebDAV (Koofr, Nextcloud, NAS)

**Koofr works well:** a free account, folders you fill from a computer or phone, and links that do
not expire (shared public links on many services do). The steps are below.

### Koofr step by step

1. Make a free account at [koofr.eu](https://koofr.eu) and put your files in a folder, for example
   `Books`.
2. In Koofr's web app open **Preferences > Password > App passwords**, make one named
   `Doc Downloader` and copy it. It works only for apps and can be deleted any time; never use the
   account password here.
3. In Doc. Downloader open **Settings > Add link**, pick **WebDAV**, and type: the title, the address
   `https://app.koofr.net/dav/Koofr/Books/` (your folder's name after `Koofr/`), your Koofr e-mail as
   the user, and the app password.
4. Or write the same as one line in `links.txt` by USB:
   `webdav = Koofr books | https://app.koofr.net/dav/Koofr/Books/ | you@example.com;APP-PASSWORD`

### Other WebDAV servers

One line per folder: `webdav = Title | address | user;password` (the login splits at the first `;`,
so a password may hold `;` but not `|`; a public server needs no login). Add link asks for the user
and the password too; the password is typed hidden.

- **Koofr:** address `https://app.koofr.net/dav/Koofr/<folder>/`. Use an **app password** (Koofr:
  Preferences > Password > App passwords), never the account password: it can be revoked any time.
- **Nextcloud / ownCloud share link** (`https://server/s/<token>`): paste it as it is; the app reads it
  through the server's public WebDAV address.
- The login is kept in `links.txt` on the card in plain text: anyone with the card can read it. It is
  never shown on screen or written to `debug.txt`, and it goes only to the link's own server (a
  redirect to another host gets no login).
- Folders come with sizes; files download in 8 MB parts. Plain WebDAV has no covers.

## File types

**Settings > File types** takes a comma-separated list such as `epub,pdf,txt`: folders and search
then show only those files, and a folder's count counts only them (folders without any are hidden).
Empty shows every file.

## Covers

A file's page loads a large cover online when Yandex has one (most epubs, PDFs and pictures). Rows
can show small covers too: **Settings > Covers in lists**: Off, Folders (each cover one request;
covers are kept on the card), Search (only in search results, which may cost one more request per
cover) or Both.

## Downloads

Tap a file to see its page and **Download**, or tap the arrow at the end of its row. Files go to
**Downloads**, **Documents** or **Public** (Settings), in a folder named after the link title
(Settings: A folder for each link). A name that is already there gets " (2)". Files over 8 MB are
fetched in 8 MB parts; leaving the app stops the download, and tapping the file again continues
with the next part. Several taps queue the files; browsing and search stay usable meanwhile.

A folder whose path is too long for an address the reader can send (about 120 Cyrillic letters) is
skipped when listing, and the app says how many. A file that changed on the server since the listing
asks for a Refresh instead of joining old and new parts. Covers kept on the card are limited to 200
files, since the app folder holds at most 512.

Only links you add are used: the app has no built-in sources.

## Tests

    python -I apps/docdownloader/test_docdownloader.py

`test/live_list.py` lists a real link (kept in `test/local-link.txt`, not committed) the way the app
does and prints the request count and sizes; it downloads nothing.
