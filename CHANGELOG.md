# Changelog

JaseTools (formerly JaseQoL) is built with AI assistance: written with Claude Code (Anthropic), directed and tested in game by Jase.

## v1.35.0 - 2026-12-29

### New
- **Outline my character** - a glowing outline around your own character everywhere, using the game's Self Highlight. It also turns up the graphics Outline Mode when that is off, which hides the outline otherwise. Off by default. Switch: Settings > Combat > Outline my character.

### Changed
- **Wishlist: Wowhead import replaces the list** - importing a best-in-slot guide now replaces the whole wishlist for that spec, your own picks and ratings included. If the list has picks on it you are asked first: the Import button turns into Replace. If none of the guide's items can be found, the list is left as it was.
- **Wishlist: same-rated items are kept** - where you already have one of a slot's items, the import now adds everything with that rating or a higher one, and leaves out only the lower rated ones.

### Fixed
- **Wishlist: ranks with a note are read** - guide rows ranked "BiS Offensive", "BiS Defensive", "Offensive Great", "BiS Set", "BIS vs Undead" and the like were skipped by the import. They now come in as BiS, Great, Good or Option.

## v1.34.0 - 2026-12-28

### New
- **US times in the clock tooltip** - with EllesmereUI installed, hovering its data bar clock, or its minimap calendar or clock tooltip, also shows the current time on the US East coast and in Los Angeles, under Server Time. Daylight saving is worked out, and the day is named when it isn't the same day there. Off switch: Settings > Skins > US times in the clock tooltip.

## v1.33.1 - 2026-12-27

### Changed
- **Plans have your alts craft what you can't** - when a plan needs something this character can't make and an alt can, that alt now gets the job. The plan popout and Plans page go through it in order: buy what's missing, send the materials to the alt, collect them there, buy any vendor items, make it, send it back. The box before a plan names who makes what and what is still to buy. With Make sub-materials only when cheaper on, an alt is only asked when the materials you still have to buy cost less than buying the item made. Cancelling the plan, or buying the item yourself, takes the alt's job away too. Plans you already have open switch over by themselves.

### Fixed
- **Plans told you to make things you can't** - a recipe known only by an alt was treated as this character's own, so a plan could give you a make step, and materials to buy, for something you couldn't craft.

## v1.33.0 - 2026-12-27

### New
- **Rested XP per character** - the Buffs page (`/jbuff`) has a Rested column: each character's rested XP as it stands now, as a share of a level, worked out from where it logged out. An inn or city gains 5% of a level every 8 hours, anywhere else a quarter of that ("not in inn"), up to 150% of a level. The Legacy perk Well Rested is counted too, at 4% a rank on both the speed and the most it holds. A "+" means the character's rank isn't known yet, so it may have more. Hover a row for the XP, the rank and how long until it is full. Each character shows after its next login. Off switch: Settings > Alts > Rested XP per character.
- **Stop tracking a character** - right-click a character on the Buffs page, or `/jbuff hide <name>`, to take it off the list. The Not tracked button, or `/jbuff show <name>`, brings it back.

## v1.32.1 - 2026-12-25

### Changed
- **Buff timers: icons and tooltips** - each buff's column heading on the Buffs page shows the buff's icon, and hovering it shows the game's own tooltip for the buff with its spell ID. `/jbuff here` lists every buff on you with its spell ID, the number to give `/jbuff add`.

### Fixed
- **Buff timers recorded nothing** - a watched buff could read as not up while it was on you, and the figures could be wiped as you logged out, so other characters showed "-". Buffs are now also looked for in your buff list (by spell ID, then by name), and the last reading is kept through the logout.
- **Characters that share a first name** - buff timers and Chat windows for new characters filed each character under its first name only, so two characters with the same first name were treated as one. They now use the whole name. Characters show on the Buffs page again after their next login.

## v1.32.0 - 2026-12-25

### New
- **Buff timers** - JaseTools remembers how long each character had left on the buffs you watch when you logged out, so you can see which alt still has its world buffs without logging in. The new Buffs page (`/jbuff`, under Alts) lists every character with a column per buff; every heading sorts on click. It starts with Rallying Cry of the Dragonslayer (22888) and 460939. Add a buff by spell ID on the page or with `/jbuff add <spell ID>`; right-click its heading or `/jbuff remove <spell ID>` to stop watching it. JaseTools works out whether timers stop or keep running while a character is logged out, and shows the time left to match. A character is listed once you have logged in on it with this version.

## v1.31.0 - 2026-12-25

### New
- **Chat windows for new characters** - the first time you log in on a character, JaseTools adds three chat tabs after General and Combat Log: Whisper (whispers), Party (party, raid, raid warnings and instance chat) and Guild (guild, officer and guild achievements). A tab the character already has is left as it is, General is not changed, and a tab you close afterwards stays closed. A box then offers a reload, which the new tabs need. Off until you switch it on in Settings (/jq), under Chat; `/jchat` makes any missing tabs on the character you are on.

## v1.30.1 - 2026-12-23

### Changed
- **JaseTools looks the same for everyone** - JaseTools now ships its own font and always uses it, instead of following the font EllesmereUI is set to. Windows, panels and the GuildOS and Mastercraft skins look the same on every machine, with or without EllesmereUI and whatever profile it is on. The new font file needs a full game restart, not a /reload.

## v1.30.0 - 2026-12-23

### Changed
- **Wishlist import skips what you have beaten** - importing a Wowhead guide now leaves out a slot's items rated the same as or lower than one you already have (in your bags, bank or worn), unless you have the item itself. Own a Great head and only the BIS head and yours come in. You wear two rings and two trinkets, so there the second best you have sets the bar. Picks already on your list are left as they were, and the chat line says how many were left out.
- **Item and recipe lists rebuilt for 1.60.1.71619** - 61 new epics (item level 65 to 75) can be found in the Wishlist search and by a Wowhead import, 621 items have their current quality and item level, and recipes have their current materials (several Enchanting and Blacksmithing recipes changed).

## v1.29.1 - 2026-12-21

### Fixed
- **Errors in the menu** - the Errors entry could not be read while its page was open (orange on amber). It is dark on amber like every other open page.
- **Settings** - a switch's slash command no longer sits on top of the end of its description.
- **Send mats** - on the picked profession, the name of who gets its materials was dark on a dark button. It keeps its class colour.
- **Figures in a narrow window** - a page's last figure (Inventory's total worth, for one) was left off when the window was not wide enough for full spacing. The figures now move closer together to fit.

### Changed
- **Plans figures** - the top of the Plans page counts what is on it: recipes to hand over, quests to plan for and the gold their items cost, as well as jobs, alts and what to make or buy. Noughts are left off.
- **Inventory** - with every character shown, no character button is lit (picking all of them is the same as picking none), and the summary line that repeated the figures is gone.
- **Send mats** - item-type headings in your bags are short enough to read ("FOOD & DRINK" rather than "CONSUMABLE: FOOD...").

## v1.29.0 - 2026-12-21

### New
- **The Ledger look** - JaseTools has its own look now instead of borrowing EllesmereUI's: amber on black, lines instead of boxes, one set of colours on every page, panel, popup and tooltip. It still uses the game font EllesmereUI is set to when that is installed.
- **Figures at the top of every page** - the numbers you open a page for are across its top in large type: things to do and gold to post on Today, gold made today, this week and this month on Market, what a plan still needs on Plans, picks still to get on Wishlist, quests done in the Dungeon Journal, skill and what you can make now in Professions, and so on.
- **Window opacity** - choose how see-through JaseTools windows are (Settings > Look).
- **Fade while moving** - JaseTools windows fade right down while your character moves and come back when you stop, so an open window never hides the road. Pick how far it fades, or switch it off (Settings > Look).
- **Keyboard shortcuts** - with the mouse over the JaseTools window, Alt+1 to Alt+9 open its pages (each page shows its number in the menu) and Esc closes it. Off in combat (Settings > Look).

### Changed
- **Clearer pages** - sections have a gap above them, a larger heading and a stronger line beneath; the figure that matters on each line is brighter than the words around it; item lines show the item's icon.
- **Buttons** - every button is a solid block that brightens under the mouse and turns amber when it is switched on. Buttons down the side of a list are one width.
- **One way of showing what is picked** - the open page, tab, dungeon, recipe, spec or settings group is an amber block with dark text everywhere.
- **Today page** - click a section's heading to open its page (the separate Open buttons are gone), and each heading says how many lines it has.
- **Skins** - the Mastercraft, GuildOS and Dungeon Journal skins now give those addons the Ledger look, and the Mastercraft and GuildOS skins no longer need EllesmereUI.
- **XP in chat** - "XP +N" is green and the rested part amber, to match the rest of JaseTools.
- **Scrolling** - the Errors page and the hand-in picker scroll with the mouse wheel and show a thin marker instead of the game's scroll bar.

## v1.28.2 - 2026-12-16

### Fixed
- **Dungeon runs no longer go negative for no reason** - the gold tracker read any coin that left your bags with no window open as something the run spent, so runs in a dungeon with no vendor in it could show 30g of expenses and a negative total. Coin now counts as looted only when the game says so in chat ("You loot 3 Silver", a quest reward), and only spending at a vendor window (repairs, buying) is an expense. Coin that comes or goes any other way is listed as **Other coin (not counted)** in the run's tooltip and income list. Runs already in the history are corrected the next time you log in.

## v1.28.1 - 2026-12-16

### Fixed
- **Auto combat log no longer repeats itself** - with other logging addons installed (Archon Logger, EllesmereUI), "Combat log started." could print five times in a row on entering a dungeon, each one setting off the other addon's warning. The game sometimes won't say whether it is logging; that is no longer read as "off". The chat line now prints only when the game confirms the log is on, and while the game won't answer JaseTools tries again every 30 seconds instead of on every check. A log that really is off is still restarted at once.

## v1.28.0 - 2026-12-15

### New
- **Gold tracker** - gold per hour for each play session and gold per dungeon run, live and kept as history (`/jgold`, or **Gold per hour** in the JaseTools window). A run is stamped when you zone in and when you zone out, and numbered ("Zul'Farrak 7"); a chat line gives its gold, time and rate as you leave. Gold made is the coin you loot plus what the items you loot are worth, less what you spend: an item is priced when it drops, at its auction price less the cut when there is a scan price and it isn't soulbound, else at vendor price. Mail, auction house and trade money is kept apart as the wallet change.
- **Gold panel** - a small card you can drag anywhere shows the session's rate and, in a dungeon, the run you are in. Click it for the history, right-click to start a new session, hover for coins, items and expenses.
- **Gold history** - three lists, every heading sortable: each dungeon run, the runs added up by dungeon (average time, average gold, rate, best run), and each session. Click a run or session to see its income item by item; click an item to leave it out of the total. Right-click a row to remove it.

## v1.27.2 - 2026-12-15

### Fixed
- **Wowhead best-in-slot import** - a guide row that pastes with the item and its source run together ("Phantomspeaker Mask Phantomspeaker Mask Kathris (Hyjal Summit)") is now read as the item, so the newer gear imports instead of being listed as not found. The page's "Best in Slot Guides" link is no longer mistaken for an item.

## v1.27.1 - 2026-12-15

### Fixed
- **Wishlist knows the new gear** - the item list is rebuilt for game build 1.60.1.71427, adding 392 items, the Hyjal Summit loot among them. The Wowhead best-in-slot import no longer reports those as not found, and they show up in the Wishlist search.

## v1.27.0 - 2026-12-13

### New
- **Auto combat log** - the combat log now starts by itself whenever you are in a raid or dungeon and stops 30 seconds after you leave. It checks again on every zone change, every boss pull and every time you enter combat, so running back in after a wipe can't leave a kill unlogged. Switches for raids, dungeons and the chat line are under Combat in Settings (`/jq`).

## v1.26.1 - 2026-12-11

### Changed
- **DoT kill skull is bigger** - the skull that shows when your DoTs will finish a mob off is now about 1.7 times the health bar's height, centred on the bar and overhanging it, so it is easy to spot.

## v1.26.0 - 2026-12-11

### New
- **HoT and DoT forecast** - on EllesmereUI's health bars, a striped section shows what your own DoTs still have to deal (dark red, over the end of the mob's health, with a skull when they will finish it off) and what your HoTs still have to heal (over the missing health). Separate switches for HoTs, DoTs, the skull, unit frames, raid and party frames and nameplates. `/jtick test` shows a sample.
- **Sell plan at the auction house** - while you have a sell plan, a panel beside the auction house lists what is left to post, how many are in your bags and the price each. Post next lists the marked row; a click on a row posts one listing of that material. Headings sort on click.

### Changed
- **Send mats panel** fits its list: as tall as what is in it, scrolling after 12 rows, with no empty box when there is nothing to send.
- **Plan popout** sits beside the Send mats panel at the mailbox and the sell plan panel at the auction house instead of under them.

## v1.25.0 - 2026-12-10

### New
- **Plan popout follows the window** - while the trade, mail, auction house or bank window is open, the plan popout sits at that window's right edge, so the step you do there and its button are next to it. It goes back to where you dragged it when the window closes. On by default; switch it off under Plan popout in the settings.
- **Mats to trade in the popout** - with a trade open and mats to hand over, the popout shows those mats, whether the trade window has exactly them, and a **Fill trade** button, even when no plan is running.

### Fixed
- **Mats to trade with two lists** - only the list you are trading is checked against the trade window; the other no longer reports its items as wrong.

## v1.24.0 - 2026-12-10

### New
- **Mats to trade** - a recipe you price and plan on the Plans page (an enchant someone else casts for you) now leaves its materials listed under **Mats to trade** once the plan is over, so you know what to hand over. With a trade window open, **Fill trade** puts in the exact amounts, splitting a stack where needed. It won't add to a window that holds anything else or too many of something, and after filling it checks the window has exactly that craft's materials and says so, or says what to take out. What you trade comes off the list by itself; **Remove** drops a list you no longer need. A craft that needs more than six stacks takes two trades.
- **Enchant tooltips in Recipe prices** - hover an enchant in the Recipe prices list to see what it gives. Recipes that make an item show the item, as before.

## v1.23.0 - 2026-12-08

### New
- **Today page** (`/jt`) - the JaseTools window now opens on "Today on <character>": one list of what to do now, each line with its button. Price freshness, the job another character is waiting on, your plan's next step, what to post, relist, make, buy, sell and flip, which character to log in on next, crates and quest items, gear runs and hand-ins.
- **Sell plan for materials** - after a full scan, Market > Sell lists the materials worth selling now and posts them one click at a time. Prices match the lowest listing and never go under it.
- **Today's market plan** - Market > Today and one chat line at login: the day's best moves, with a flip budget (10g / 50g / 200g / no limit) showing outlay and expected return. Vendor flips work both ways: buy at auction to vendor, and buy from a vendor to post.
- **Measured selling speed** - JaseTools keeps the listed count at each of your scans, so "how fast it sells" is measured between scans a few hours apart instead of guessed from daily falls (which count expired listings). Scan two or three times a day. Rows carry a confidence tag: proven, measured selling, seen leaving or guess, with a sortable **Sure** column.
- **Relist expired auctions** from the Today page, one click each.
- **Do next** button on the Plans page, **Send to all** at the mailbox, a **Worth** column and right-click "send some" in Alt Inventory.
- **Wishlist** - a rating menu on picks, Undo remove, a compact dungeon tracker, pick counts beside each dungeon in the Journal and a "My picks" filter.
- **Help page** with every slash command and **Reset panel positions**. New commands: `/jt`, `/jplan`, `/jq help`.

### Changed
- **Menu follows the daily loop** - Today, then Gold (Market, Professions), Alts (Plans, Send mats, Inventory), Gear, Panels, JaseTools. "Requests" is now **Plans** everywhere, "Mats" is **Materials**.
- **One login chat line** instead of several, and the Plans page no longer opens by itself at login, the bank or the mailbox.
- **Every list heading sorts on click** (click again to reverse, a third time for the default order), with the same colours, money text and wording across pages.
- **Deposits are read from the game** at the auction house instead of estimated, listing lengths are the real 2 / 8 / 24 hours, and post buttons name a listing length where you have sold the item three or more times.
- **Professions window** fits small screens, remembers the craft count per recipe and can hide the gold columns.
- **Settings** are grouped like the menu, with short descriptions, Open buttons and what each switch needs.

### Fixed
- **Vendor flip prices were wrong** - they used what a vendor charges, not what a vendor pays. White weapons and armour nobody buys are left out.
- **Sales of stackable items were booked at 1c each**, and some sales were dated wrongly. The first login repairs the ledger's history once.
- **A reload during a scan counted as a fresh scan.**
- **Fill crate button stayed on screen** after the JaseTools window was closed (it could end up over the map).
- **Plans said to smelt Dark Iron** on characters that never learned it. It is only a make step for a character whose Smelting window has shown the recipe.
- **Switched-off tweaks did a few things anyway** - 14 cases fixed. Nothing is saved under "Unknown" or "?" in the first seconds of a login.

## v1.22.0 - 2026-12-07

### New
- **Mats view in the Market tab** (`/jmarket mats`) - every crafting material you and your alts hold, with what it's worth now, how its price compares with the last 30 days, which way it's heading (change a week) and a hint: sell while it's high, sell soon while it's falling, hold or buy while it's low. Search to look up any material. Price history comes from Auctionator's saved history plus JaseTools' own daily notes.
- **Sell raw or craft first** - the Mats view's **Craft +** column shows how much more a unit earns made into something by your best known recipe than sold as it is (ore into bars, cloth into bolts...). Hover a material for every recipe that uses it, what each pays a unit, and who knows it.

### Changed
- **Daily price notes cover every crafting material** - the sales ledger's daily auction price note now includes raw materials too, not just what you craft or have sold, so their price history builds up from now on.

## v1.21.0 - 2026-12-07

### New
- **Price a recipe** - the Requests tab has a search box at the top: type any profession recipe (learned or not, enchants too, e.g. "Revelation") and a craft count to see each material with its auction price, whether making it yourself is cheaper, what you and your alts already hold, and the total. A **Plan** button turns it into a plan (bank run, alts, buy list).

### Changed
- **Wishlist in the dungeon tracker hides killed bosses** - bosses you have already killed this run drop off the list under the boss tracker, so it only shows what you can still get.

## v1.20.5 - 2026-12-06

### Fixed
- **BIS marks on the character sheet were for the wrong spec** - the rating in the corner of each gear slot (BIS, Great, #2...) was read from whichever spec was picked in the Wishlist window, so Holy gloves worn as Protection said BIS. It now uses the list of the spec you are in, and updates when you swap spec. The Wishlist window's own character panel still shows the spec picked at its top.

## v1.20.4 - 2026-12-06

### Changed
- **Rep bars are easier to see** - the reputation bars at the bottom of the Hand-in counter have a light outline, so the empty part of each bar stands out from the panel.

### Fixed
- **Error when ordering a list of things to make** - sorting a character's make list (what is made from what goes first) could throw a Lua error on the Requests tab. It now works.

## v1.20.3 - 2026-12-04

### Fixed
- **Quest items you can buy were missing from the Requests tab** - **Items your quests need** only listed what one of your characters can craft. It now lists every quest item that can change hands (made, held by an alt or bought at the auction house), each quest with its **Plan** button and what the rest costs to buy when a scan has prices. Quest-only and bind on pickup items are still left out. Common materials are found by name even if this account hasn't seen one yet.

## v1.20.2 - 2026-12-04

### Changed
- **Make sub-materials only when cheaper is now on by default** - with auction prices, a plan buys a material when that costs less than buying what it is made from. Switch it off under Settings > Professions to always make.
- **The guide's main craft says what it's short of** - in place of "you can make 0 now": the material that's missing, and whether a vendor sells it or it is sitting in your bank.

### Fixed
- **Plans chased materials all the way down** - Medium Leather was planned as made from Light Leather, made in turn from Ruined Leather Scraps, and only the scraps went on the buy list. What a made material is made from is now bought, unless the prices say making it is cheaper or you (or your alts) already hold what it takes.
- **Vendor materials missing from a To skill plan** - thread, salt and dyes were left off a leveling plan altogether. They are now its **Buy from a vendor** step, and listed in chat when you plan.
- **A guide step ran past where you could go** - at 140 of 150 a step ending at 154 asked for the crafts to 154. A step now stops at your rank's skill cap or the skill your To skill plan ends at, and says so ("x14 to be safe, to 150").

Plan again with **To skill** to rebuild a plan made before this version.

## v1.20.1 - 2026-12-04

### Changed
- **One Plan mats row on the guide** - the Wowhead guide tab now has a single row at the bottom, **Plan mats: This step / To skill** with the skill box beside it. **Plan it too** is gone (To skill covers it) and **Skip step** sits bottom right.

### Fixed
- **Plans sent you to the auction house for a material you could learn to make** - a material whose recipe a trainer teaches (Medium Leather from Light Leather, bolts of cloth, bars, blasting powder) now stays a make step even before you've learned it, marked **learn it first** with the trainer's profession and skill, in every profession. A leveling plan (To skill) counts the recipes you reach on the way. It shows in the plan, the confirm box, chat and the guide's order of work; recipes from drops or vendor patterns are not counted. Plan again with **To skill** to refresh a plan made before this.
- **Planning a guide step twice** - **This step** on a step your To skill plan already covers no longer plans its materials a second time; it says so and opens the plan.

## v1.20.0 - 2026-12-04

### New
- **One JaseTools window** - Wishlist, Dungeon Journal, Inventory, Send mats, Requests, Market, Settings and the error log are now pages of one window, picked from a menu down its left side (Gear, Alts, Gold, Panels, JaseTools) in place of separate windows and title-bar tabs. The small panels (Spec swap, Hand-in counter) are in the menu too, as show/hide switches. The slash commands open the same pages.
- **Menu on the J button** - hover the J button for a row of icons: swap spec, show or hide the Spec swap panel and the Hand-in counter. **Button menu goes down** and **Button size** are under Settings > Buttons.
- **Wishlist page with your character** - the Wishlist is its own page with your character and gear slots beside the list, as on the character sheet. Each slot shows the rating of what you wear and how many picks it has; click a slot to see only that slot, with extra lines under each pick: which bosses drop it, where it is from, and for crafted gear its materials and cost. With another spec's list open the slots show that spec's gear set (the one Spec swap puts on for it, or a gear set named after the spec). A **Wishlist** button at the top of the character sheet opens the page.
- **Wishlist without the Dungeon Journal** - every item you can equip is now known by name (a list that comes with JaseTools), so search, add by name and the Wowhead import work with no other addon installed.
- **Crafted gear in the wishlist** - the tooltip of a crafted pick lists its profession, materials, how many you hold and what the rest costs at the auction house (prices need an Auctionator or Mastercraft scan).
- **Plan a profession to a skill** - the Wowhead guide tab of the Professions window has a **To skill** box and a **Plan** button: every guide step from your skill to that number becomes one plan, so one bank run, one round of alts and one buy list. Recipes you haven't learned yet are planned too, from a recipe list that comes with JaseTools. Planning again replaces it.

### Changed
- **Guide steps aim for Wowhead's "to be safe" crafts** - skill-ups aren't certain, so a step now asks for the guide's "to be safe" count where it gives one, not the average (Light Armor Kit 1-40: 43, not 41).
- **Wishlist alerts for every spec** - a drop that only another spec's list wants now alerts too, headed OFFSPEC with the spec's name; an item wanted by more than one spec says which.
- **A step whose recipe you haven't learned** can still be planned with Plan step, and shows the guide's notes (limited stock, reputation needed).

### Fixed
- **Wowhead leveling guide import** - the page now copies without Materials and Source headings on each step, and such a paste lost every step's materials, source and craft count. It reads both layouts now. **Import your guides again** to get the counts.
- **Doubled source text on imported wishlist picks** - "Living Crown Living Crown (Leatherworking Leatherworking)" is now "Leatherworking"; saved lists are tidied.

## v1.19.0 - 2026-12-04

### New
- **Wowhead best-in-slot import** - the Wishlist page of the Dungeon Journal has an **Import from Wowhead** button. Open the best-in-slot gear guide for your spec on Wowhead, press Ctrl+A and Ctrl+C, then paste into the box and press Import. Each slot's list becomes the guide's items in its order, with the guide's rating. Picks of your own that the guide doesn't mention stay underneath. Items are found by name in the Dungeon Journal's loot, the items JaseTools has seen and Polestar's item list (crafted, PvP and vendor gear mostly needs Polestar installed); a name that can't be found is listed in chat, to add by item ID.
- **Ratings on wishlist picks** - a pick is rated **BIS**, **Great**, **Good** or **Option**, as Wowhead's guides rate gear. The rating shows in place of #2, #3 on the Wishlist page, loot cards, drop alerts, your character sheet and the dungeon tracker. The BIS button on a pick is now a rating button: click it to go through BIS, Great, Good, Option and no rating. A pick with no rating still shows its place on the list.

### Changed
- **Dungeons by value counts ratings** - BIS counts 5, Great 3, Good 2 and Option 1 (a pick with no rating: #1 counts 3, #2 2, lower 1). The **#1 picks** column is now **Great**.

## v1.18.0 - 2026-12-03

### New
- **Pick the item to enchant** - in the Professions window an enchant shows an **Enchant on** row under its materials. Click it to pick one of the items the enchant fits, from your bags or what you wear, and Make (now **Enchant**) puts it straight on that item. Right-click the row to clear it; with nothing picked you get the game's enchant cursor as before. The pick is kept while it still fits the recipe shown.
- **Wowhead leveling guide** - the guide tab of the Professions window now reads a plan from Wowhead's profession leveling guides. On the Wowhead page pick your guide, select its Steps list (or Ctrl+A the whole page) and copy; in the **Wowhead guide** tab press **Import from Wowhead** and paste. Rods to make once show as tool steps until you own one, steps with nothing to craft show the guide's own words, trainer reminders show on the step they come before, and recipes you swapped in on Wowhead are followed. Kept per profession for all your characters; **Import again** replaces it.

### Changed
- **The guide tab no longer uses Mastercraft** - it is always there, with or without Mastercraft installed. Mastercraft's docked panel and the Where to learn it button are gone from this window; a recipe you haven't learned shows Wowhead's source and cost instead. Guides have to be imported once per profession.
- **Crafting progress bar shows enchants** - an enchant is a cast, not a craft, and the bar now shows it too.
- **Items in your bags come first in the enchant picker** - on an item in your bags one click casts the whole count without the game asking. On an item you wear the game asks "replace?" before every cast and casts one a click: worn picks say so, and the question comes up with its Yes under your mouse.

## v1.17.0 - 2026-12-02

### New
- **Spec swap** - `/jspec` opens a small window with a button for each of your two specs. Click the one you aren't in and JaseTools switches to it, then equips the gear set, switches to the EllesmereUI profile and sets the group role (tank, healer or damage) you picked for it. **Set up** in the window picks a gear set, a profile and a role for each spec; clicking the spec you are in puts them back on. They also follow a switch made from the talent window. The role is set while you are in a party or raid, and again when you join one. `/jspec swap` switches to the other spec.

## v1.16.1 - 2026-12-02

### New
- **Vendor run in plans** - when what a plan makes needs something a vendor sells (thread, vials, dyes, coal) and you don't hold enough, the plan gets a **Vendor run** step before the make step, with how many to buy. The Requests window lists the same under **Buy from a vendor**.

### Changed
- **Plan step headings** - a step now leads with what to do (**Vendor run**, **Bank run**, **Auction house**, **Make**), then who does it.
- **Mats mail has no message text** - mail sent by Send mats and Request from alts no longer carries a message, so it leaves the inbox by itself once its items are taken. The requests' subject is now "Requested mats (JaseTools)". Mail sent before this update keeps its text.
- **Name and subject on the Send Mail page** - both senders also fill in the recipient and the subject on the page, so a mail the game doesn't send by itself only needs a press of Send.

### Fixed
- **Collect the mail** stayed on a plan after the mail had been taken out while other items were still outstanding. It now goes as soon as nothing an alt sent is left in your mailbox.

## v1.16.0 - 2026-12-02

### New
- **Hand-in counter** - `/jhandin` opens a small window that counts the items and currencies you pick: from your bags or currencies with **+ Add**, by dropping an item on it, or by ID for things you don't hold yet. Give a counter its hand-in size (say 8 beads a hand-in) and it shows how many hand-ins you hold, how many more you need for the next, and the reputation and XP they pay. Click a row to set items, rep and XP per hand-in and the faction; with **Update these when I hand in** ticked they are learned when you complete the quest.
- **Reputation bars in the counter** - under the counters is a bar for each faction they hand in to, with your standing and the hand-ins in your bags drawn as a lighter stretch after the fill. **+ Add > Reputations** adds a bar for any other faction, so several reputations can be watched at once; right-click a bar you added to take it away.
- **Hand-ins on the reputation bar** - for the faction you are watching, the hand-ins in your bags are drawn on EllesmereUI's reputation bar up to where it will be once they are handed in, with the count and rep on the bar and in its tooltip. Its own switch, on by default.

## v1.15.0 - 2026-11-30

### New
- **Wishlist in the dungeon tracker** - in a dungeon, the Dungeon Journal's boss tracker gets a list underneath of the wishlist picks you still need from each boss (BIS or rank, hover for the item), and a count on each boss portrait, green when one is your BIS. Killed bosses stay listed, dimmed. Picks on your other specs' lists are shown with the spec. Its own switch, on by default.

## v1.14.1 - 2026-11-30

### Changed
- **Wishlist drop alert is a toast** - a small card near the top of the screen with the item's icon, its name, where it is on your list and whether to roll Need (a green edge means Need). It fades after ten seconds or on a click, and up to three stack. It replaces the raid-warning text; the chat line and sound stay. `/jwishtoast` shows a sample.

## v1.14.0 - 2026-11-30

### New
- **Loot wishlist** - a ranked list of the gear you want, per slot and per spec, like a best-in-slot sheet. Right-click any loot card in the Dungeon Journal (new view) to add it; the **Wishlist** button opens the page, where each slot has its picks with Up / Down, a **BIS** mark and **+ Add** with a search over every dungeon's drops. Items that aren't dungeon drops can be added by item ID or name.
- **Wishlist drop alert** - when a wishlist item comes up for a loot roll, or is in a loot window you open, a chat line, an on-screen warning and a sound say where it is on your list and whether to roll Need: your BIS, your #1, a lower pick, or no need because you already have a better one. Every spec's list is checked.
- **Wishlist on the character sheet** - gear you're wearing that is on the picked spec's list shows its rank (#2) or BIS in the corner of its slot.
- **Wishlist: Dungeons by value** - ranks the dungeons by the picks you still need from them (BIS 5, #1 3, #2 2, lower 1), with items, BIS and #1 counts. Click a heading to sort, click a dungeon to open its loot. What you own, or own a better pick or the BIS for, doesn't count.
- **Wishlist: vendor sources** - opening a vendor that sells a wishlist item saves the vendor, zone and cost as that item's source, for every character.
- **Professions window: My stock** - a toggle next to Can make and Skill ups. On, materials you and your alts already have count as free, so the profit of a craft is what it sells for less only what you'd still buy.

### Fixed
- **Plans see what you buy at the auction house again** - the game now hides the "You won an auction" chat line from addons, so the plan never counted a purchase and said "Nothing from the buy list was bought". Purchases are now picked up from the buy itself.
- **A plan no longer disappears once its materials are in** - it stays, with what's left to make, until the last item is made.
- The sales ledger no longer logs an error on every system chat line the game hides from addons.

## v1.13.1 - 2026-11-29

### Changed
- **Market: Make fills in the Professions window** - **Make 15** opens the profession that makes it with the recipe picked and the Crafts box filled in, and plans whatever materials your bags are short of. Items an alt makes have **Plan N** instead of a dead **Alt** button: it plans the materials for that alt.
- **Market: sort by any column** - click a heading to sort by it, again to reverse, a third time for the usual ranking. Each view remembers its sort.
- **Professions window: click a material to make it** - clicking a material or sub-material row the open profession makes crafts it right there (what's short, or one craft). Shift-click still links it, ctrl-click previews it, right-click still sets "always buy".
- **Item rows everywhere** - shift-click links and ctrl-click previews on every item row, including Send mats, mail setup, the plan sidebar and the Requests list.

### Fixed
- Buttons that did nothing now say why: Make in combat, a Summon item with no known quest chain, a Hub tab that's switched off, shift-click on Explore when everything is explored, and a Settings switch that needs another one on first.
- The sidebar **Request** button no longer makes an "x0" request from a Crafts box of 0.
- Pressing K or the micro-menu button no longer tries to open your last profession twice.

## v1.13.0 - 2026-11-29

### New
- **Market tab: sales ledger and craft advisor** - records every auction you post and what became of it (sold and how long it took, expired, cancelled, the sale mail's money, deposits lost), learns what really sells and recommends what to make for steady gold a day: Make, Test, Stop, Items, Log and Summary views, with a Steady / Balanced / Bold style. `/jmarket` (or `/jsales`). The Professions window can also sort recipes by gold a day.
- **Plan quest items** - the Requests tab lists the items your quests still need that one of your characters can craft (bars, potions, gear), with a **Plan** button each: bank run, alts, make and buy, as for a recipe. Quest drops are left out.
- **Plans keep the craft** - a plan made for a recipe or a Mastercraft step keeps the craft itself as its last step ("the goal") until you've made it, instead of disappearing once the materials are in. Picking that recipe again fills in the crafts still to make.
- **Craft order** - a plan's make steps are numbered in the order they depend on each other (bars, then casings, then the bomb). Steps that wait say what for, the next one says **next: click**, and clicking any of them makes its parts first. When a batch ends the next one starts by itself if the game allows it; otherwise the plan's button names what's next.
- **Mastercraft guide: click a row** - clicking a row of the guide tab picks that recipe in the middle with the crafts the guide asks for, ready for Make or Plan mats.
- **Mastercraft guide: Make next, Plan it too and a skill bar** - **Make next** works down the order of work one batch at a click, **Plan it too** adds the next guide step to the same plan, and a bar shows how far your skill is into the step. When a guide step's craft is made, a box offers to plan the next step.
- **Plans make sub-materials (switch)** - turn off making sub-materials (heavy leather from light, bars from ore) so they go on the buy list instead; **Sub-mats: make / buy** in the Professions window flips it, and right-clicking a material always buys just that one. **Make sub-materials only when cheaper** (off by default) makes them only when that costs less than buying them made.
- **Confirm plans first** - before a plan is made, a box sums it up: bank run, from alts, to make, vendor and to buy with its gold. Switch it off in Professions.
- **Plan for another character** - right-click **Plan mats** to plan a recipe for an alt that makes it: its alts (and you) get jobs to send to it.
- **Undo** - **Clear plan** turns into **Undo clear** for 15 seconds, also in the Requests tab, and **Skip step** can be taken back with **Undo skip**.
- **Request plan: NOW marker, progress and compact view** - the step you're on has an accent stripe and a **NOW** label, the heading names it, later steps are dimmed, thin bars show steps done and how much of each make step is made, and **-** shrinks the popout to the step you're on.
- **Buy list by item type** - the Requests tab's buy list is grouped by item type with each price, a total and where the prices came from and how old they are.
- **Auction house check** - leaving the auction house says what from the buy list you bought and what's still to buy. Auctions you win count as bought straight away (they're in the mail).

### Changed
- **Quest items are never mailed** - items a quest in your log needs stay in your bags when a plan sends mats or Send mats mails a category, and plans don't ask an alt for items its own quests need.
- **Plans add up** - planning several things no longer counts the same stock twice: what one plan takes from your bank or alts, the next one doesn't count on again.
- **Taking the plan's mail out** is automatic by default (untick auto to stop it).
- **Login reminder** - logging in on an alt with a job lists what to send and to whom, and says it on screen too.
- **Material rows** in the Professions window show a small icon for where each one comes from (bags, bank, alts, make, buy, vendor).
- **Plan mats in Mastercraft** goes through the same planner as the Professions window (confirm box, the craft kept as the last step).

## v1.12.2 - 2026-11-26

### Fixed
- **Professions window faded on flight paths** - it now only fades while you're running, jumping or falling, and stays fully visible while you fly.

## v1.12.1 - 2026-11-26

### New
- **Professions window: profit and sorting** - every recipe in the list shows the profit of one craft (green when it pays, red when it loses), and **Sort** switches between the game's order, profit high first and profit low first.
- **Professions window: skill-up chevrons** - the game's own chevrons show each recipe's skill-up chance, instead of coloured names.
- **Professions window: Plan and Mastercraft guide tabs** - the right side has two tabs. **Mastercraft guide** shows the step you're on as a work order: what to make first (sub-crafts, each with its own **Make**), then the main craft, plus **Plan mats for all of it**, **Skip step** / **Undo skips**, and **Where to learn it** for recipes you haven't learned. Mastercraft's own panel is one button away.
- **Professions window: opens from the Professions overview** - pressing K (or the micro-menu button) goes straight to the JaseTools window on the profession you used last, instead of stopping at WoW Forever's Professions overview. **All professions** opens the overview itself.
- **Professions window: what's missing besides materials** - a recipe that needs an anvil, forge or tool you aren't near says so in red, and **Make** waits until you are.
- **Professions window: fades while you move** - while your character moves the window drops to 20% so you can see where you're going (fully visible again when you stop, or with the mouse over it).
- **Professions window: Clear plan** - drops this character's whole plan from the Plan tab.
- **Professions window: turning it on** - its own **Professions** group in `/jq`, and a **JaseTools view** button on the game's profession window that switches it on and opens it.
- **Request plan: auction house step** - what no alt has is a numbered step of its own before anything is made from it, with prices, a **Shopping list** button at the auction house, and it ticks itself off once you've bought the items.
- **Request plan: stock on hand** - each material of a make step is its own row with how many are in your bags (and bank or mail), coloured by whether you have enough; hover it for where every one is, alts included.
- **Request plan: one click makes** - make in the plan opens the right profession on the press and makes on the release, so one click does both.
- **`/jprof debug`** - records every step of opening a profession, to find out what goes wrong.

### Changed
- **Crafting progress bar** is the Professions window's bottom strip while it's open, and is no longer an EllesmereUI Unlock Mode element.
- **Make** in the Professions window presses the game's own Create button, and chat says so if no craft starts.
- **Profession buttons** use the game's own list of your professions to open them.
- **Requests tab** no longer opens by itself at a bank or mailbox while the plan popout is on.

### Fixed
- **The game's profession window broke** (giant search box, Create bar across the screen) after using the Professions window: it is now moved out of sight instead of being shrunk.
- **Professions sometimes opened in the game's window** after Classic view or on the first open of a session.
- **Crafting progress bar** could count past the batch ("13 / 1").
- **Make in the plan** said it had opened a profession when it hadn't; it now checks.
- **The Mastercraft guide tab** could be missing until Mastercraft finished loading.

## v1.12.0 - 2026-11-25

### New
- **Professions: one window** (off by default: `/jq profView`) - opening one of your own professions shows a single JaseTools window instead of the game's. Left: your recipes, grouped as the game groups them, coloured by skill-up chance, with how many you can make, search, and **Can make** / **Skill ups** filters. Middle: the recipe you picked, with its materials for any number of crafts (need / have / alts, and where each comes from), **Make**, **Make all** and **Plan mats**. Right: your request plan, docked there with all its buttons, and Mastercraft's mini guide under it (**Show / hide**). Buttons along the top switch to your other professions. **Classic view** opens the game's own window; other people's professions always use it. `/jprof` reopens the JaseTools window.
- **Gold in the Professions window** - every recipe in the list shows what one craft costs in materials; hover it for what the result sells for and the profit or loss. For the picked recipe each material shows its cost: bought on the auction house, or made yourself from its own materials when that is cheaper (hover a material to compare the two). Under it: the total for the crafts you typed, what is still to buy after your own stock and your alts, and the profit or loss. Prices come from your last Mastercraft or Auctionator scan; vendor goods are not counted.
- **Dungeon Journal view: what was missing** - quests now show their **Rewards** (items, "choose one", XP, money and reputation) for nearly every quest, the reputation a quest needs and where you stand, a **Leads to** line that opens the follow-up quest, what a follow-up offers later, which chain steps are done inside the dungeon, and tags for repeatable, profession-only and attunement quests. Quests that are not available (not in WoW Forever, not for your race) are greyed with the reason and no longer counted. Bosses show the journal's own labels (Paladin Mount Quest Boss, 0.5 Quest Event), optional and grouped bosses, the note under their name, their quest, and loot chests. Loot shows random enchantments, extremely rare drops, what two drops combine into, proper trash sources, the journal's item tips in the tooltip, pinned drops first and a section for probable drops.

### Changed
- **Click to make opens the profession** - the plan's make step now opens the profession that makes the item by itself (after that profession has been opened once), then a second click makes it.
- **Dungeon Journal view: quest counts** - repeatable and unavailable quests are left out of "x of y quests".

## v1.11.0 - 2026-11-25

### New
- **Plan mats in Mastercraft** - the step shown in Mastercraft > Professions gets a **Plan mats** button on its NEEDS tile. One click plans everything the step still needs: a bank run for what's in your own bank or mail, a request to your alts for the rest, and the buy list (an Auctionator shopping list when Auctionator is installed) for what nobody has. Hover it to see where each material will come from. Clicking it again plans the step afresh. Has its own switch (`/jq mcRequest`).
- **Bank runs** - what a plan needs from the requesting character's own bank or mail is now a step of its own, with a **Take from bank** button that moves exactly the planned amounts into your bags in one press. The profession window's Request button plans it too.
- **Make what's missing** - when nobody has enough of something you can smelt or craft, the plan gathers what it's made from and adds a **make** step: for example bars from the ore in your bank. Click the make row (or the **Make** button) to craft it in the open profession window; for bars the Smelting window is opened for you. Smelting is known without opening the window first.
- **Take from mail** - a button that takes just the plan's items out of your mailbox, one attachment at a time. Mail with a COD is left alone.
- **Auto ticks on plan steps** - every bank, mail and send line in the request plan has an **auto** tick. Ticked, that kind of step does itself when you open the bank or mailbox: takes from the bank, takes from the mail, sends the mail (once everything is in your bags). One tick per kind of step, for all characters; off by default.
- **Crafting progress bar** - while you craft a batch in a profession window, however it was started, a bar shows the whole batch: a tick for every craft, how many are done and the time left. Drag it to move it. With EllesmereUI it is an Unlock Mode element (JaseTools > Crafting Progress) that you can move, resize and size-match like the XP bar. Has its own switch (`/jq craftProgress`).
- **Cancel plan** - the Requests tab starts with what your plan is for and a **Cancel plan** button that drops all of it.

### Changed
- **Request plan button** - the popout's button now offers whatever can be done where you are: Take from bank at a bank, Take from mail or Send at a mailbox, Make once everything is fetched.

## v1.10.0 - 2026-11-25

### New
- **Fill crate button** - the Requests tab has a **Fill crate** button (top right) whenever a waylaid crate can be filled from what's in your bags. Each click fills the next one; the button says how many are left. Crates that still need something from your bank, mail, a craft or an alt are left alone until the items are in your bags.
- **Request plan: items with tooltips** - every item in a step is its own row with its icon and where it is (take from bank, take out of your mail, in bags). Hover a row for the item's tooltip; shift-click links it in chat. Items no alt has are rows too.

### Changed
- **Request plan finishes when the mail is collected** - once everything has been sent and none of it is left in your mailbox, the plan closes by itself and chat says so. While it waits there's a **Done** button to finish it by hand.
- **Logging in with a job shows only the request plan** - the full Requests tab no longer opens at login while the popout is on (it still does if you switch the popout off). Opening a bank or mailbox with a job still opens it.

### Fixed
- **Request plan stayed up after collecting the mail** - a plan with everything sent could stay listed after its mail had been taken.

## v1.9.1 - 2026-11-25

### Changed
- **Request plan: each step broken down** - under every step the popout now names the items and where they are: what to take from the bank, what to take out of the mail, what is already in bags, and how many to send to whom. Long lists wrap onto the next line instead of being cut off, an alt that isn't parked near a bank says so, and the "No alt has" line names up to six items.
- **Request plan: Details opens and closes** - the **Details** button closes the Requests tab when it's already open, instead of only opening it.

### Fixed
- **Request plan: the close button** showed ".." instead of an x.

## v1.9.0 - 2026-11-25

### New
- **Request plan popout** - while a request for mats is open, a small **Request plan** box shows on every character with the plan step by step: who has already sent (ticked, with how many), who is next and where they are parked, and this character's own step with its **Pull from bank** / **Send** button. Progress is remembered across characters. Drag it to move it; **x** hides it until you log in again or make a new request; **Details** opens the Requests tab. Has its own switch (`/jq requestMini`).

### Changed
- **Requests: the last step is collecting the mail** - once every alt has sent, the request stays as "collect the mail" until the character who asked has been to a mailbox, instead of disappearing when the last mail goes out.

## v1.8.1 - 2026-11-23

### Fixed
- **Settings: every group always shows** - the list down the left of the Settings tab always has all nine groups (Exploring included), even if a group's switches didn't load; such a group says to quit the game fully and start it again. In a short window the groups get shorter so none falls off the bottom.

## v1.8.0 - 2026-11-23

### New
- **Send mats: recipes go to the right alt** - every unbound recipe in your bags (patterns, plans, schematics, formulas and the like) is now sent to the alts with the profession it teaches, without adding each one in `/jmats`. On by default for Leatherworking, Tailoring, Engineering, Blacksmithing, Cooking, Alchemy, First Aid, Enchanting and Fishing; each has a **Recipes: on/off** button in `/jmats` beside the BoE gear one. It doesn't check whether the alt already knows the recipe.

## v1.7.0 - 2026-11-23

### New
- **Explore challenge waypoints** - in Legacy Challenges (Adventure > Eastern Kingdoms / Kalimdor), every place of an Explore challenge you haven't found yet shows its coordinates as a button where the tick would be. Click it for a TomTom waypoint and the world map opened on the zone, with the ground that explores the place outlined and filled in pink; shift-click for every place still missing in that challenge, ctrl-click for the waypoint only, right-click to clear. Places drop off as you explore them. Works without TomTom too (no arrow, the map shows where to go).
- **Show this zone's places on the map** and **Show every zone's places on the map** - two switches (off by default, also in OpenMap's menu under JaseTools) that draw every place still to explore in pink on the world map, OpenMap's or the game's own: for the zone the map shows and the one you're in, or for all of Eastern Kingdoms and Kalimdor at once. `/jq exploreShowZone`, `/jq exploreShowAll`.
- Where to stand for each place comes from OpenMap's exploration data (OpenMap contributors, MIT).

## v1.6.0 - 2026-11-22

### New
- **Error log** - every JaseTools error is now recorded, even the ones it catches quietly so the game's own windows keep working: what went wrong, where, how often and when. `/jq errors` shows it in a window you can copy from (to send to Jase); `/jq errors clear` empties it. Errors from JaseTools that reach the game, and actions the game blocked because of JaseTools, are logged too - the game and BugSack still see everything. Chat says so the first time an error turns up in a session ("Tell me about JaseTools errors", in the new Troubleshooting group with the AH debug log).

## v1.5.4 - 2026-11-22

### Fixed
- **"FontString:SetText(): Font not set" errors** with the game's default bags and loot window (no EllesmereUI): the QST quest-item tag set its text before it had a font. It now starts with one. The tag also runs inside the bags' and loot window's own refresh, where anything going wrong broke them, so it can no longer throw into that code, only accepts item IDs and links, and keeps its data in JaseTools instead of on the game's bag buttons.

## v1.5.3 - 2026-11-22

### Fixed
- **Escorts could still be auto-accepted** (Suntara Stones was): EllesmereUI's auto-accept can run before the quest page is on screen, and the guard only looked once it was. It now checks the quest being offered straight away.
- Escorts whose text doesn't say so are covered too: Suntara Stones is known, and any quest you accept whose objectives read like an escort is learned - never auto-accepted again on any of your characters, and your group still gets the warning. `/jq escort` still marks any by hand.

## v1.5.2 - 2026-11-22

### Changed
- **Send mats: who gets each profession, at a glance** - the profession list has a "Who gets it" column ("Po T.", "Po T. +1" or "nobody"); click it for a dropdown of your characters with a tick each (and their skill) to switch them. Replaces the bar at the bottom of the window.
- **New Settings page** - groups down the left (Experience, Quests, Dungeon Journal, Alts, Selling & auction house, Professions, Skins, Buttons) with how many of their switches are on, the group's switches on the right with proper on/off switches, and a search box that finds any setting. Settings that need another one sit indented under it and grey out while it's off (e.g. XP breakdown and the missed-XP reminders under Experience in chat).

### Removed
- **Resizable profession window** - it made the window bigger but not what's inside it. The profession window is back to the game's own size after a reload.

## v1.5.1 - 2026-11-22

### New
- **XP chat switches** - "XP breakdown" off shows just the XP and the mob or quest ("XP +351 (Tar Lurker)"); "Missed XP: Well-Rested" and "Missed XP: Well Fed" turn each red missed-XP reminder off on its own.

### Fixed
- XP in chat missed your XP buffs on kills (it said "no Well-Rested" with 2 stacks up): the game hides buff details while you're in combat, when kill XP arrives. JaseTools now remembers your XP buffs whenever it can read them and uses that in combat, dropping any that have run out.
- The missed note shows the share too, with the breakdown in light orange: "missed 29 (8%) (no Well-Rested 3%: 11, no Well Fed 5%: 18)".

## v1.5.0 - 2026-11-22

### New
- **Cheapest way to finish a crate** - when your characters can't fill a waylaid crate, JaseTools prices the shortfall of every bundle off your last auction house scan (Mastercraft's, which knows how many are listed at each price, or Auctionator's, whichever is newer) and names the cheapest: e.g. "buy 12 Mithril Ore for 72s and make 12 Mithril Bar - plus 8 in your bank". It counts smelting when you can, and the crate tooltip says it too. With Auctionator, **Search AH** looks the items up for you.
- **Auctionator shopping list** - the Requests tab ends with "Buy on the auction house": everything the plan says to buy (each crate's cheapest shortfall, request items none of your alts have), with a **Shopping list** button that makes it an Auctionator shopping list called "JaseTools" (exact names and amounts; replaced each time). At the auction house Auctionator searches it straight away.
- **Experience in chat** - every XP gain gets a chat line (WoW Forever only shows kill XP floating over the mob): the mob or quest it came from, and the gain split into normal, rested (blue) and each XP buff (green: the 5% food buff, Well-Rested from the sleeping bag...), e.g. "XP +588 (Tar Lurker, 285 normal + 285 rested + 18 Well-Rested)". The game only reports the total, so the buff shares are worked out from the buffs' percentages (they multiply the whole kill, rested bonus included - checked against real kills). When a buff is missing it adds in red how much XP you missed and what share, with the breakdown in light orange, e.g. "missed 46 (8%) (no Well-Rested 3%: 17, no Well Fed 5%: 29)": Well Fed counts for kills only, Well-Rested (up to 3 stacks) for kills and quests.

## v1.4.0 - 2026-11-22

### New
- **Waylaid crates in the Requests tab** - every waylaid crate in your bags is listed with each of its bundles and whether your characters can fill it (counting your bags plus your alts' bags and banks). JaseTools picks the easiest bundle (fill it now from your bags, else the fewest alt logins) and shows who has it; **Request** asks your alts for the missing part and gives them the usual jobs (pull from bank, send). Two crates never count the same items.
- **Crates count smelting** - if you have Mining, ore counts as bars for a crate (Copper, Tin, Bronze, Silver, Iron, Gold, Steel, Mithril, Truesilver, Dark Iron, Thorium; plus any recipe JaseTools has seen in a profession window). Your own bars and ore come first, then alts' bars, then ore from alts sent to you to smelt; Steel says how much Coal to buy. If you can't smelt it, it says who can.
- **Crate tooltips** - hovering a waylaid crate says whether you can fill it and from where, e.g. "fill it now with 20 Mithril Bar: 8 in your bank, make 12 from 12 Mithril Ore".
- **Flag items your quests need** - items a quest in your log asks for that a vendor would also buy (like Scorpok Pincer) get a yellow "QST" tag on their bag slot, a "Needed for: <quest> (3/8)" line on their tooltip, and a big warning if you sell one, so you can buy it back. Stays on until you hand the quest in.
- **Quests category in EllesmereUI bags** - the All Items view gets a Quests category holding every quest item: pure quest items and anything a quest in your log needs (like Scorpok Pincer). It updates as you pick up and hand in quests. Items you assigned to a category yourself stay where you put them.

### Changed
- Request from alts and waylaid crates now count every character's **bags, bank and mailbox**, yours included. An alt's job says what to take out of their mail before pressing Send (the mailbox is used before the bank, since they're there to send anyway), and Pull from bank never takes more than the bank part.
- The QST tag uses the same font, size, outline and corner as EllesmereUI's own BoE / item level text.
- All JaseTools settings are now only on the JaseTools window's Settings tab (`/jq`, the J button or the minimap button). The JaseTools section is gone from EllesmereUI's options and from the game's Options > AddOns list.

### Fixed
- Waylaid crates ignored what was in your own bank (and mail), so a crate could say "have 0" while you had the bars.
- A crate you can't fill yet now names the bundle you're furthest along with as "closest" (and says how many you have), not just the one with the smallest shortfall.

## v1.3.1 - 2026-11-22

### New
- **Minimap button** - a round J button on the edge of the minimap: click for the JaseTools window, right-click for settings, drag it round the minimap to move it. Own toggle.

### Fixed
- The J button was invisible in v1.3.0 (its icon pointed at a folder that doesn't exist after the rename).
- Alts, Send mats and Requests looked empty when the game reported a blank realm name: JaseTools now uses your last real realm name instead, and moves anything filed under the blank one back. Nothing was lost.

## v1.3.0 - 2026-11-22

### New
- **Don't auto-accept escort quests** - accepting an escort starts it straight away, so when EllesmereUI's Quest Tracker auto-accepts quests, escort quests are now left open for you to accept when your group is ready (a chat line says why). Escorts are spotted by the game's Escort tag or the quest text; `/jq escort` marks the open quest as an escort, `/jq escort no` as not one. In a group, JaseTools also tells everyone: a whisper to each party member and a party chat message (raid chat in a raid), "Escort detected - do not auto-accept or auto hand in", once per quest every 10 minutes (toggle: Tell the group about escort quests).
- **Auction house debug log** (off by default) - `/jahlog on` records everything that happens at the auction house: each call and which addon made it, the server's replies, error messages and blocked actions, and a "NO REPLY" line (plus a chat note) when a post gets no answer within 10 seconds. `/jahlog` shows the latest lines, `/jahlog mark <note>` adds a note. Saved when you log out or `/reload`.
- **Copper price warning at the auction house** - WoW Forever's auction house won't post single items (gear, recipes, scrolls) when the price has copper in it: the sell window just hangs (Blizzard know, and suggest leaving copper out for now). Posting a single item with copper in its price now warns you to relist at whole silver. Stackable goods post fine with copper.
- **Lockpicking** is a Send mats category, for sending lockboxes to a rogue alt (alts with Lockpicking get it by default).

### Changed
- **JaseQoL is now JaseTools.** Every name you see says JaseTools (window, button, settings, chat lines start "JaseTools:"); `/jasetools` works alongside `/jq`. The addon folder, your saved settings and the GitHub address are unchanged, so nothing needs reinstalling.
- Dungeon Journal: reward items in a quest's Rewards line are item links - hover one for its tooltip, shift-click to link it in chat.
- Send mats: the Jewelcrafting and Inscription tabs are gone (neither is in WoW Forever).
- Send mats setup: items already assigned to another category show it after their name, e.g. "Jet Black Feather (Leatherworking)".

### Fixed
- Bank contents weren't read at all on WoW Forever (its bank is bank tabs): the alt inventory, item tooltips, Send mats and Requests now see what's in each character's bank. Open each bank once to record it.
- Two characters with the same first name (e.g. two Jaseones with different last names) overwrote each other: characters are now kept under their full name. Existing records, Send mats choices and requests are moved across at login. Log in on each once (and open their bank) to refresh them.
- The login job message no longer ends in a double full stop ("to Jaseone B..").

## v1.2.0 - 2026-11-20

### New
- **Request mats from alts** - in your profession window, a side panel shows the selected recipe's reagents for N crafts (need / have / on your alts); **Request** asks your alts for what's missing. JaseQoL plans who sends what (fewest logins, alts parked in a bank town, bags before bank) and gives each alt a job in the new **Requests** tab: **Pull from bank** takes out exactly what's needed, **Send** mails exactly that to you. Right-click a requested item to keep some on each alt. The Requests tab opens by itself when you log in on an alt with a job. Works with the modern profession window (the panel sits on its left, starts from the game's craft count, and can be dragged and resized). Vendor-bought reagents (thread, dyes, vials, flux...) are shown as "vendor" and never requested; JaseQoL also learns what each vendor you visit sells. **Drill-down**: when nobody has enough of a reagent you can make (Bolt of Linen Cloth), it requests that recipe's reagents instead (Linen Cloth), up to three levels down; recipes are learned when you open a profession window.
- **Resizable profession window** - drag the grip in the profession window's bottom-right corner to make it bigger; it stays that size. Right-click the grip to reset.
- **Party check** in the Dungeon Journal's Quests tab: party names on each quest coloured by status (done / in log / not started), and where each member is in a quest chain ("<- Bob" on the step they're at). Party members who run JaseQoL share done and chain progress; for others the game tells whether it's in their log. Checks by itself when you open Quests in a group, or press Party check.

### Changed
- Dungeon Journal quest details are coloured by kind: items you need (orange), start-from items (gold), items given and rewards (green), notes (yellow), start / turn-in places (blue), optional quests (purple).
- Alt tracking remembers where each character is parked and learns which towns have a bank.

### Fixed
- A Lua error at login ("AltData.lua:64: table index is nil") when the game reports your skills before it knows your character's name.
- "JaseQoL has been blocked from an action only available to the Blizzard UI": the keep-amount box no longer uses the game's popup system, and the Dungeon Journal swap waits until you're out of combat.

## v1.1.1 - 2026-11-19

### Changed
- A fresh addon description in the AddOns list and in WowUp, covering every tweak.
- Release notes now come from this changelog, so WowUp's Changelog tab shows what's new in each update.
- JaseQoL now says plainly that it's built with AI assistance (Claude Code), in its addon info, README and changelog.

## v1.1.0 - 2026-11-19

### New
- **Alt tracking** - remembers each character's professions and what's in their bags, bank and mailbox (bank and mail are read when you open them).
- **Alt counts on item tooltips** - item tooltips list which of your characters on this realm have the item: bags, bank, mail and a total.
- **Alt inventory** (`/jinv`) - every item on all your characters on this realm, with search and per-character / bags / bank / mail filters.
- **Send mats to bank alts** (`/jmats`) - assign materials to professions (or "Bank"); alts get the categories of the professions they have, switchable per alt. At the mailbox, pick an alt and press **Send mats**: every unbound stack for them is mailed, 12 per mail.
- **All BoE gear** option per profession - unbound Bind on Equip weapons and armour go along too; on for Enchanting by default.
- **JaseQoL window** - Inventory, Send mats and Settings as tabs in one window, opened from a **J button you can drag anywhere** or the minimap's addon menu.
- **Settings tab** - every tweak with an On/Off switch, a one-line description and a tooltip; a Reload UI button when a switch needs one. `/jq` or right-click the J button.
- **Warn when selling BoE items** - a big warning when a Bind on Equip item is sold to a vendor, so it can be bought back.
- **Mastercraft skin** - Mastercraft in the EllesmereUI style: EUI window frames, neutral panels, your accent and font (on Mastercraft's flat Classic look).
- **GuildOS skin** - GuildOS in the EllesmereUI style: neutral dark windows, your accent instead of its gold, your font (on GuildOS's flat style).

### Changed
- Characters show as **first name + last initial** ("Jaseone B."); mail goes to the full WoW Forever name. Last names come from your own logins or EllesmereUI's records.
- The Send mats panel steps past an open letter and EllesmereUI's alt list, and moves to the left when there's no room.
- Send mats messages wrap onto two lines and also print in chat.

## v1.0.2 - 2026-11-19

### Changed
- A full-size J image for the GitHub profile picture (WowUp shows it next to the addon). No in-game changes.

## v1.0.1 - 2026-11-19

### New
- The **J icon** in the AddOns list.

## v1.0.0 - 2026-11-19

### New
- **XP level colour** - unit frame and nameplate level text coloured by whether the mob gives XP: red, orange, yellow, green, grey (grey = no XP).
- **Dungeon Journal skin** - the Dungeon Journal window in the EllesmereUI style.
- **Dungeon Journal: new view** (`/jdj`) - a list-based journal: dungeon list, bosses, a loot grid with filters, quests with status, chains, needed items, summon chains, Show on map / Show turn-in, Share and Track. Classic view is one click away.
- Every tweak has its own on/off switch (Options > AddOns > JaseQoL, EllesmereUI options, `/jq`).
