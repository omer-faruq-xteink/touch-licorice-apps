# File Bridge

Move files between the reader and a computer on the same Wi-Fi, with no cable and no SD card swap.
**Receive** downloads files from the computer's outbox folder into the reader's **Public** folder.
**Send** copies a file from the reader to the computer's inbox folder. Large files are moved in
64 KB pieces, so a broken connection resumes where it stopped instead of starting again.

- **Receive tab:** tap **Check the computer** to list the outbox and download anything new. A
  progress bar shows the file being downloaded.
- **Send tab:** choose the folder (Public, Pushed Books, Pushed Images, Pushed Fonts or Fonts), then
  tap a file. The file itself stays on the reader.
- **Settings tab:** the computer's address and the PIN. Both stay in this app.

## Set up the computer

Any computer with Python 3 works (Mac, Windows or Linux). The server uses only the standard library.

1. Download the project and open a terminal in its folder.
2. Make two folders: one for files to send to the reader (the outbox) and one for files that come
   back from the reader (the inbox).
3. Start the server:

   ```
   python3 tools/filebridge_server.py --outbox ~/XteinkOutbox --inbox ~/XteinkInbox --port 8080
   ```

4. The server prints a line `PIN: 123456`. Write it down. Keep the terminal open while you use the
   reader; closing it stops the server.
5. Note the computer's address on the Wi-Fi, for example `192.168.1.20`.

Put files in the outbox folder before you tap **Check the computer**. File names cannot contain
`\ / : * ? " < > | ~`; those characters become `_`.

## Set up the reader

1. Open **Settings**, tap **Computer address**, and type the address with the port, for example
   `192.168.1.20:8080`. Leave out the port to use 8080.
2. Tap **PIN**, type the six digits from the terminal on the keypad, then **OK**.
3. Go to **Receive** and tap **Check the computer**. The line under the tabs shows
   `Connected to …` when it works.

The PIN is a new random number each time the server starts. Use `--pin 123456` (any six digits) to keep
the same PIN. Enter the new PIN in Settings after each restart unless you use `--pin`.

## Troubleshooting

- **Not connected: …** : the reader cannot reach the computer. Check that the server is running,
  that the reader and the computer use the same Wi-Fi (2.4 GHz works; 5 GHz networks are not seen by
  the reader), and that the address is right.
- **Wrong PIN** : the PIN on the reader does not match the one the server printed when it started.
- **Transfer interrupted** : tap **Check the computer** (or pick the file again on Send). The transfer
  continues from the last piece that arrived; nothing is sent twice.
- **Name already exists** : the reader saves a new copy as `name (2).epub`. The computer never
  overwrites a finished file in its inbox.
