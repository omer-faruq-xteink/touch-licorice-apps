# Contacts

An address book on the reader, without a connection. Open a contact and scan its QR code with a phone
camera: the phone offers to add it (iPhone and Android camera apps read vCard codes).

## Importing

Export your contacts and copy the file to `AppFiles/contacts/` on the card by USB (a copy from the
Xteink store has its own folder name: the app shows it):

- **Phone**: Contacts > Share or Export (a `.vcf` file).
- **Google Contacts**: Export, as vCard or Google CSV.
- **Outlook**: File > Open & Export > Import/Export > Export to a file > CSV.
- **Excel or a hand-made list**: save as CSV (comma, semicolon or tab; a names row on top is best).

Then **Import** (or Menu > Import a file) and tap the file.

- **vCard** (2.1, 3.0, 4.0): you see how many contacts it has, how many are already here (same name
  and phone), and each contact with ‹ ›. **Import**, or with contacts already here **Add N new** or
  **Replace all**. Photos are left out.
- **CSV**: a check page before anything is imported. Each column shows its name, the value of the
  current row and where it goes (Full name, First name, Last name, Mobile, Work phone, Home phone,
  Phone, Email, Work email, Company, Job title, Address, Website, Birthday, Note or Skip), guessed
  from the names row (English and Turkish names, Google and Outlook exports). Tap a column to change
  where it goes; ‹ › step through the rows, and "Becomes:" shows what the row turns into.
  - **Names row: yes / no**: whether the first row holds the column names.
  - **Text**: the file's encoding. UTF-8 and UTF-16 are found by themselves; an old Windows file is
    read as Western (1252) or Turkish (1254), and a tap switches if the letters look wrong.
  - Empty columns are hidden. Several columns for one field are joined (Street + City + Postal code
    become one address); Google's "Phone 1 - Type" sets the kind of the number beside it, and
    several numbers in one cell (`:::`) become separate phones.

Contacts already here (same name and phone) are not added twice.

## Using it

- The list is sorted by name; ‹ › or the side buttons turn pages, a swipe too.
- **Search**: a name, company, email or part of a phone number (accents do not matter: "yilmaz" finds
  "Yılmaz").
- **A contact**: its QR code and fields. Left / right side buttons open the previous / next contact.
  A card too long for one code leaves out the note, then the address, and says what it left out. In
  dark mode the code is drawn so that it stays black on white.
- **Edit**: tap a field to change it, change its kind (a number that is really a work phone), or
  remove it; **Add field**; **Delete contact**. A long press on a row in the list offers Edit and
  Delete too. **Menu > New contact** starts an empty one.
- **Sleep screen** (on a contact's page): that contact becomes the reader's sleep screen, a business
  card with the name, a large QR code, the job, phone and email. The reader asks once; tap **Sleep: on**
  then **Stop using** to give the sleep screen back. Editing the contact updates the card.
- **Menu > Export all** writes every contact to `contacts-export.vcf` in the same folder.
- **Menu > Delete all** empties the book.

Contacts are kept in the app's own files (deleted with the app); Export all keeps a copy.

## Notes

- Nothing is sent anywhere: the file is read on the reader and the QR code is shown on its screen.
- Up to 5000 CSV rows are read at a time.
- API 2.26 (QR codes from 2.1, the app folder from 2.9, dark mode from 2.12).

Thanks to [@Dtrieb](https://github.com/Dtrieb) for the idea.

Test: `python -I apps/contacts/test_contacts.py`
