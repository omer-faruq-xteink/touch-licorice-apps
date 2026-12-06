-- Last Seen's settings: the houses (room names), their people and how the clues are worded.
-- make_bank.py reads this file too (how many themes, rooms, people and victims, which furniture
-- a house has), so a case in the banks names its theme, rooms and people by their place here:
-- add at the end, never reorder.
--
--   furniture  the kinds a cell can hold, by number (1..9); block = nobody can stand there;
--              on = the words for a person on it ("sat on a chair")
--   say        the clue templates: %p the person, %q a second person, %r a room, %f a furniture
--              kind, %o its "on" words. A theme's own say replaces some of them.
--   themes     title, story, rooms (8: { name, short }, short for a narrow room), cast (letters A
--              to F, two people each: { name, role }; a case's suspect A is one of the two A's...),
--              victims (3: { name, role }, all with V), furn (the furniture kinds the house has)

local furniture = {
  { key = 'table', name = 'table', block = true },
  { key = 'shelf', name = 'bookshelf', block = true },
  { key = 'piano', name = 'piano', block = true },
  { key = 'plant', name = 'plant', block = true },
  { key = 'rack', name = 'wine rack', block = true },
  { key = 'chair', name = 'chair', on = 'sat on a chair' },
  { key = 'sofa', name = 'sofa', on = 'sat on a sofa' },
  { key = 'bed', name = 'bed', on = 'was on a bed' },
  { key = 'rug', name = 'rug', on = 'stood on a rug' },
}

local say = {
  inroom = '%p was in the %r.',
  notin = '%p was not in the %r.',
  on = '%p %o.',
  near = '%p was next to a %f.',
  row = '%p was in the same row as a %f.',
  col = '%p was in the same column as a %f.',
  edge = { '%p was in the top row.', '%p was in the bottom row.',
           '%p was in the leftmost column.', '%p was in the rightmost column.' },
  dir = { '%p was somewhere north of %q.', '%p was somewhere south of %q.',
          '%p was somewhere west of %q.', '%p was somewhere east of %q.' },
  same = '%p was in the same room as %q.',
  apart = 'Nobody was diagonally next to %p.',
}

local themes = {
  {
    title = 'Ashby Manor',
    story = 'A storm, a dinner party, and a body at Ashby Manor before midnight.',
    rooms = { { 'Hall', 'Hall' }, { 'Study', 'Study' }, { 'Library', 'Library' }, { 'Kitchen', 'Kitchen' },
              { 'Parlour', 'Parlour' }, { 'Dining room', 'Dining' }, { 'Conservatory', 'Conserv.' }, { 'Ballroom', 'Ballrm' } },
    cast = {
      { { 'Ada', 'the cook' }, { 'Alma', 'the maid' } },
      { { 'Bruno', 'the butler' }, { 'Basil', 'the gardener' } },
      { { 'Clara', 'the niece' }, { 'Cyril', 'the chauffeur' } },
      { { 'Dora', 'the housekeeper' }, { 'Desmond', 'the doctor' } },
      { { 'Edwin', 'the secretary' }, { 'Elsa', 'the governess' } },
      { { 'Felix', 'the nephew' }, { 'Flora', 'the painter' } },
    },
    victims = { { 'Lord Vane', 'the host' }, { 'Viola Ashby', 'the heiress' }, { 'Mr Vickers', 'the family lawyer' } },
    furn = { 1, 2, 3, 4, 5, 6, 7, 8, 9 },
    say = { inroom = '%p was seen in the %r.', notin = '%p never set foot in the %r.' },
  },
  {
    title = 'Gull Rock Light',
    story = 'Fog around Gull Rock, the boat not due for days, and one fewer at breakfast.',
    rooms = { { 'Lamp room', 'Lamp' }, { 'Watch room', 'Watch' }, { 'Kitchen', 'Kitchen' }, { 'Bunk room', 'Bunks' },
              { 'Oil store', 'Oil' }, { 'Radio room', 'Radio' }, { 'Workshop', 'Wkshop' }, { 'Porch', 'Porch' } },
    cast = {
      { { 'Amos', 'the assistant keeper' }, { 'Anya', 'the radio operator' } },
      { { 'Bram', 'the fisherman' }, { 'Bess', 'the cook' } },
      { { 'Cora', 'the painter' }, { 'Callum', 'the mechanic' } },
      { { 'Dougal', 'the supply skipper' }, { 'Dee', 'the birdwatcher' } },
      { { 'Ewan', 'the coastguard' }, { 'Effie', 'the keeper\'s sister' } },
      { { 'Fergus', 'the diver' }, { 'Fiona', 'the photographer' } },
    },
    victims = { { 'Vaughn', 'the head keeper' }, { 'Vesna', 'the inspector' }, { 'Old Vic', 'the boatman' } },
    furn = { 1, 2, 4, 5, 6, 7, 8, 9 },
    say = { inroom = '%p was up in the %r.', same = '%p kept %q company in one room.' },
  },
  {
    title = 'Pinecrest Lodge',
    story = 'Snowed in at Pinecrest Lodge: the road closed, the lifts stopped, a guest found cold.',
    rooms = { { 'Lobby', 'Lobby' }, { 'Lounge', 'Lounge' }, { 'Boot room', 'Boots' }, { 'Sauna', 'Sauna' },
              { 'Bar', 'Bar' }, { 'Kitchen', 'Kitchen' }, { 'Games room', 'Games' }, { 'Ski shop', 'Shop' } },
    cast = {
      { { 'Anders', 'the ski instructor' }, { 'Agnes', 'the receptionist' } },
      { { 'Birgit', 'the chef' }, { 'Benny', 'the lift operator' } },
      { { 'Carl', 'the snowboarder' }, { 'Cleo', 'the journalist' } },
      { { 'Dmitri', 'the mountain guide' }, { 'Daisy', 'the bartender' } },
      { { 'Erik', 'the doctor' }, { 'Ella', 'the photographer' } },
      { { 'Frida', 'the pianist' }, { 'Franz', 'the groundsman' } },
    },
    victims = { { 'Viktor', 'the owner' }, { 'Valerie', 'the ski champion' }, { 'Mr Voss', 'the investor' } },
    furn = { 1, 2, 3, 4, 5, 6, 7, 8, 9 },
    say = { notin = '%p kept out of the %r.', apart = 'Nobody stood diagonally next to %p.' },
  },
  {
    title = 'The Alder Theatre',
    story = 'Opening night at the Alder Theatre, and the curtain never went up.',
    rooms = { { 'Stage', 'Stage' }, { 'Wings', 'Wings' }, { 'Green room', 'Green' }, { 'Foyer', 'Foyer' },
              { 'Box office', 'Box' }, { 'Dressing room', 'Dressing' }, { 'Prop store', 'Props' }, { 'Orchestra pit', 'Pit' } },
    cast = {
      { { 'Arthur', 'the director' }, { 'Ava', 'the understudy' } },
      { { 'Bea', 'the prompter' }, { 'Boris', 'the stagehand' } },
      { { 'Celia', 'the costume maker' }, { 'Conrad', 'the leading man' } },
      { { 'Dario', 'the composer' }, { 'Delia', 'the dresser' } },
      { { 'Esme', 'the dancer' }, { 'Elias', 'the lighting man' } },
      { { 'Fanny', 'the usher' }, { 'Frank', 'the stage manager' } },
    },
    victims = { { 'Valentina', 'the leading lady' }, { 'Mr Varga', 'the producer' }, { 'Vince', 'the critic' } },
    furn = { 1, 2, 3, 4, 5, 6, 7, 8, 9 },
    say = { inroom = '%p was waiting in the %r.', same = '%p shared a room with %q.' },
  },
  {
    title = 'The Corvin Museum',
    story = 'After hours at the Corvin Museum: the alarms silent, the doors locked, the cases dark.',
    rooms = { { 'Entrance', 'Entry' }, { 'Fossil hall', 'Fossils' }, { 'Map room', 'Maps' }, { 'Coin room', 'Coins' },
              { 'Gift shop', 'Shop' }, { 'Office', 'Office' }, { 'Sculpture hall', 'Statues' }, { 'Archive', 'Archive' } },
    cast = {
      { { 'Alba', 'the restorer' }, { 'Amir', 'the guard' } },
      { { 'Bianca', 'the archivist' }, { 'Barnaby', 'the donor' } },
      { { 'Chen', 'the cleaner' }, { 'Clio', 'the student' } },
      { { 'Dawit', 'the electrician' }, { 'Diana', 'the tour guide' } },
      { { 'Emre', 'the head of security' }, { 'Edith', 'the trustee' } },
      { { 'Freya', 'the photographer' }, { 'Fabio', 'the courier' } },
    },
    victims = { { 'Dr Varro', 'the curator' }, { 'Vera', 'the night guard' }, { 'Mr Vale', 'the collector' } },
    furn = { 1, 2, 3, 4, 5, 6, 7, 9 },
    say = { inroom = '%p was among the exhibits in the %r.', notin = '%p did not go into the %r.' },
  },
  {
    title = 'The Marigold',
    story = 'The riverboat Marigold, halfway down the river by night, and a cry from below decks.',
    rooms = { { 'Deck', 'Deck' }, { 'Saloon', 'Saloon' }, { 'Galley', 'Galley' }, { 'Wheelhouse', 'Wheel' },
              { 'Cabin', 'Cabin' }, { 'Engine room', 'Engine' }, { 'Purser\'s office', 'Purser' }, { 'Lounge', 'Lounge' } },
    cast = {
      { { 'Abe', 'the pilot' }, { 'Annie', 'the cook' } },
      { { 'Beau', 'the card dealer' }, { 'Bonnie', 'the stewardess' } },
      { { 'Cal', 'the engineer' }, { 'Cassie', 'the fiddler' } },
      { { 'Dex', 'the deckhand' }, { 'Dolly', 'the dancer' } },
      { { 'Eli', 'the purser' }, { 'Etta', 'a passenger' } },
      { { 'Flint', 'the stoker' }, { 'Faye', 'the bride' } },
    },
    victims = { { 'Captain Vell', 'the captain' }, { 'Verity', 'the singer' }, { 'Mr Vance', 'the gambler' } },
    furn = { 1, 2, 3, 4, 5, 6, 7, 8, 9 },
    say = { near = '%p was right beside a %f.', same = '%p and %q were in one room.' },
  },
}

return { furniture = furniture, say = say, themes = themes }
