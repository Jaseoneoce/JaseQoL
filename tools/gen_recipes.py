"""Build Data/Recipes.lua: how crafted gear is made (profession, skill, materials).

    python -I gen_recipes.py <build> <SpellEffect.csv> <SpellReagents.csv> <SkillLineAbility.csv>
                             <SkillLine.csv> <ItemSparse.csv> <Item.csv> <SpellName.csv> <ItemEffect.csv> <out.lua>

The CSVs are wago.tools DB2 exports for the game build, with hotfixes:
    https://wago.tools/db2/<Table>/csv?build=<build>&useHotfixes=true
Only recipes that make something you wear or wield are kept (the loot wishlist
is what reads them). One line per recipe:
    item made <tab> profession <tab> skill needed <tab> material:count,material:count
and one line per material: id <tab> quality <tab> name.
Every profession recipe is kept too, by its name (the Professions window plans a
leveling guide's steps from them, learned or not):
    profession <tab> recipe name <tab> item made (0: none) <tab> how many <tab> skill needed <tab> 1 (a trainer teaches it) or 0 (an item does: a drop, a vendor) <tab> materials
A recipe that makes no item (an enchant) has its spell kept too, for its tooltip:
    profession <tab> recipe name <tab> spell
"""
import csv
import io
import sys

build, f_effect, f_reagents, f_ability, f_line, f_sparse, f_item, f_spell, f_itemeffect, out = sys.argv[1:11]
csv.field_size_limit(10 ** 9)

NOT_GEAR = {0, 18, 19, 24, 27}      # as gen_items.py: not worn or wielded
PROFESSION_CATEGORIES = {"9", "11"}  # secondary, primary


def rows(path):
    with io.open(path, encoding="utf-8", newline="") as f:
        for r in csv.DictReader(f):
            yield r


gear = {int(r["ID"]) for r in rows(f_item) if int(r["InventoryType"] or 0) not in NOT_GEAR}
names = {int(r["ID"]): (r["Display_lang"], int(r["OverallQualityID"] or 1)) for r in rows(f_sparse)}
professions = {r["ID"]: r["DisplayName_lang"] for r in rows(f_line) if r["CategoryID"] in PROFESSION_CATEGORIES}

# spell -> (profession, skill needed)
learnt = {}
for r in rows(f_ability):
    if r["SkillLine"] in professions:
        spell = int(r["Spell"])
        rank = int(r["MinSkillLineRank"] or 0)
        # the level it stops giving skill at, less a third of the way, is a fair "needed" when none is stored
        if rank <= 1:
            low = int(r["TrivialSkillLineRankLow"] or 0)
            rank = max(rank, low - 25 if low > 25 else 0)
        learnt[spell] = (professions[r["SkillLine"]], rank)

reagents = {}
for r in rows(f_reagents):
    mats = []
    for i in range(8):
        item, n = int(r["Reagent_%d" % i] or 0), int(r["ReagentCount_%d" % i] or 0)
        if item > 0 and n > 0:
            mats.append((item, n))
    if mats:
        reagents[int(r["SpellID"])] = mats

recipes = {}   # item made -> (profession, skill, mats); the lowest spell ID wins
for r in sorted(rows(f_effect), key=lambda r: int(r["SpellID"])):
    if r["Effect"] != "24":     # create item
        continue
    item, spell = int(r["EffectItemType"] or 0), int(r["SpellID"])
    if item in gear and item in names and spell in learnt and spell in reagents and item not in recipes:
        recipes[item] = learnt[spell] + (reagents[spell],)

# every profession recipe, by (profession, name); the lowest spell ID wins
spell_names = {int(r["ID"]): r["Name_lang"] for r in rows(f_spell)}
makes = {}     # spell -> (item, how many)
for r in rows(f_effect):
    if r["Effect"] == "24" and int(r["EffectItemType"] or 0) > 0 and int(r["SpellID"]) not in makes:
        makes[int(r["SpellID"])] = (int(r["EffectItemType"]), max(1, int(float(r["EffectBasePointsF"] or 1))))
by_item = {int(r["SpellID"]) for r in rows(f_itemeffect) if r["TriggerType"] == "6"}   # spells an item teaches
trade = {}
trade_spell = {}
for spell in sorted(learnt):
    name = " ".join(spell_names.get(spell, "").split())
    if spell in reagents and name:
        key = (learnt[spell][0], name)
        if key not in trade:
            trade[key] = makes.get(spell, (0, 1)) + (learnt[spell][1], 0 if spell in by_item else 1, reagents[spell])
            trade_spell[key] = spell

mats = sorted({m for _, _, ms in recipes.values() for m, _ in ms} | {m for _, _, _, _, ms in trade.values() for m, _ in ms})
missing = [m for m in mats if m not in names]

CHUNK = 1500


def blobs(lines):
    out = []
    for i in range(0, len(lines), CHUNK):
        body = "\n".join(lines[i:i + CHUNK]) + "\n"
        assert "]==]" not in body
        out.append("[==[\n" + body + "]==]")
    return ",\n".join(out)


recipe_lines = ["%d\t%s\t%d\t%s" % (item, prof, skill, ",".join("%d:%d" % m for m in ms))
                for item, (prof, skill, ms) in sorted(recipes.items())]
trade_lines = ["%s\t%s\t%d\t%d\t%d\t%d\t%s" % (prof, name, item, n, skill, trainer, ",".join("%d:%d" % m for m in ms))
               for (prof, name), (item, n, skill, trainer, ms) in sorted(trade.items())]
spell_lines = ["%s\t%s\t%d" % (prof, name, trade_spell[(prof, name)])
               for (prof, name), v in sorted(trade.items()) if v[0] == 0]
mat_lines = ["%d\t%d\t%s" % (m, names[m][1], names[m][0]) for m in mats if m in names]

with io.open(out, "w", encoding="utf-8", newline="\n") as f:
    f.write("-- Generated by tools/gen_recipes.py from wago.tools (build %s, with hotfixes). Do not edit.\n" % build)
    f.write("-- How crafted gear is made: item <tab> profession <tab> skill <tab> material:count,...\n")
    f.write("local _, JQ = ...\n")
    f.write('JQ.RECIPES_BUILD = "%s"\n' % build)
    f.write("JQ.RECIPES = {\n" + blobs(recipe_lines) + "\n}\n")
    f.write("-- Every profession recipe: profession <tab> name <tab> item made <tab> how many <tab> skill needed <tab> trainer (1) or item (0) <tab> material:count,...\n")
    f.write("JQ.TRADE_RECIPES = {\n" + blobs(trade_lines) + "\n}\n")
    f.write("-- The materials: id <tab> quality <tab> name\n")
    f.write("JQ.RECIPE_MATS = {\n" + blobs(mat_lines) + "\n}\n")
    f.write("-- The spell of a recipe that makes no item (an enchant), for its tooltip: profession <tab> name <tab> spell\n")
    f.write("JQ.RECIPE_SPELLS = {\n" + blobs(spell_lines) + "\n}\n")

print("%d recipes for gear, %d profession recipes, %d materials (%d with no name)" % (len(recipes), len(trade), len(mats), len(missing)))
