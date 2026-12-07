GUILD KoS — shared Kill-on-Sight list for WoW: Forever
=======================================================

INSTALL
  Unzip so the folder sits at:
    World of Warcraft\_forever_\Interface\AddOns\GuildKoS\
  Everyone in the guild who wants alerts and syncing needs it installed.

TURN ON ENEMY NAMEPLATES (important)
  Detection is mostly through nameplates. Press V (or Options > Interface >
  Nameplates > Enemy) so enemy plates are always shown. Range is whatever your
  nameplate distance is. Targeting or mousing over someone also triggers a check.

ADDING PEOPLE
  /kos <reason>                 add your current enemy target
  /kos First Last <reason>      add by name (first two words = the name)
  /kos "First Last" <reason>    quotes also work
  ("/kos add ..." still works too. Use it if a name starts with a command
   word like Sync, Test, Lock or Remove: /kos add Sync Smith reason)
  Right-click an enemy's portrait or name > "Add to KoS"
  /kos                          opens the list window (add/remove, settings)

WHAT HAPPENS WHEN ONE SHOWS UP
  - Red center-screen warning + raid-warning sound
  - Skull icon over their nameplate
  - The "Kill on Sight" box lists who's nearby, level, class, and the reason
  - Your guildmates get "<you> spotted <name> in <zone>" (toggle in settings)

AVOID LIST (same-faction players you don't want to group with again)
  /avoid <reason>               add your current target (any player)
  /avoid First Last <reason>    add by name
  /avoid                        opens the list window on the Avoid tab
  Right-click a player's portrait, party/raid frame or chat name > "Add to Avoid list"
  You get an orange warning + sound when someone on it:
    - invites you to a group
    - is in (or joins) your group or raid
    - whispers you (at most once every 5 minutes per person)
  Their whispers (and yours to them) also get an [AVOID] tag in chat.
  Their tooltip also shows "Guild Avoid list: <reason>" when you mouse over them.
  It syncs with the guild exactly like the KoS list. Nothing is ever auto-declined.

GROUP FINDER (Looking For Group window)
  - Any group whose leader is on a list gets an [AVOID] or [KoS] tag and a
    tinted row.
  - Hover a group: anyone listed among its members is shown in the tooltip
    with the reason, and that group stays tagged afterwards (15 min).
  - If tags never show up, open the window and type /kos lfgcheck.

EDITING REASONS
  Open /kos (or /avoid), click a name, type the new reason, Enter.
  The change syncs to the guild; "added by" stays the original person.

OTHER COMMANDS
  /kos remove First Last   (removes from whichever list they are on)
  /kos debug     with a player targeted: shows how the game reports their name
  /kos sync      pull and push the full list with whoever is online
  /kos unlock    drag the alert box somewhere, then /kos lock
  /kos test      fake alert, to check placement and sound

SYNC NOTES
  - The list syncs over the guild addon channel. Changes are sent instantly to
    online members; when you log in it exchanges lists with whoever is online.
  - Anyone in the guild running the addon can add or remove names.
  - The newest change to a name wins, so a removal sticks even for people
    who were offline when it happened.

FOREVER / MIDNIGHT LIMITS
  Forever uses the modern client's "secret values." In open-world PvP, player names
  are readable and everything works. Inside battlegrounds and arenas the game can
  hide names and block addon chat, so expect alerts and syncing to stay quiet there.
  It's built for world PvP.

TESTS
  Install LuaJIT (brew install luajit), then from this folder run:
    luajit tests/run.lua
  The tests fake the WoW API, so they run outside the game.

  Real deaths: with /kos deathdebug on, the addon saves its last 5 deaths in GuildKoSDB.deathLog
  (WTF/Account/<account>/SavedVariables/GuildKoS.lua, written on /reload or logout).
  To keep one as a test, save it as tests/deaths/<name>.lua:
    return { record = { ...one deathLog entry... }, expect = "First Last" }
