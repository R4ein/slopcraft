# Generate ..\data_recipes.lua from client data tables exported as CSV.
#
# Development tool, not part of the addon at runtime. Needs only Windows PowerShell.
#
# Put these CSV exports (same client build) into tools\csv\ and run this script:
#
#     SkillLine.csv  SkillLineAbility.csv  SpellReagents.csv  SpellEffect.csv
#     SpellName.csv  SpellCooldowns.csv (optional)  ItemSparse.csv (optional, vendor prices)
#
# They are the client's DB2 tables, e.g. https://wago.tools/db2/<Table>/csv?build=<build>
#
# A recipe is a spell that belongs to a profession skill line (SkillLineAbility)
# and consumes reagents (SpellReagents). Its product comes from the spell's
# "create item" effect (SpellEffect). Column names can differ between builds, so
# each is looked up from a list of known spellings and the script stops with a
# clear message if one is missing.

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName Microsoft.VisualBasic

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$csvDir = Join-Path $here 'csv'
$out = Join-Path (Split-Path -Parent $here) 'data_recipes.lua'

# SkillLine.CategoryID: 11 = primary professions, 9 = secondary (cooking, first aid).
$professionCategories = @(11, 9)
# SpellEffect.Effect values that create an item.
$createItemEffects = @(24, 157)
# Cooldowns at or above this many milliseconds mark a recipe as a "cooldown craft".
$cooldownMs = 60 * 60 * 1000

$invariant = [Globalization.CultureInfo]::InvariantCulture

function Open-Table([string]$name, [bool]$required) {
    $path = Join-Path $csvDir "$name.csv"
    if (-not (Test-Path $path)) {
        if ($required) { throw "missing $path. See the top of this script for the list of tables." }
        return $null
    }
    $parser = New-Object Microsoft.VisualBasic.FileIO.TextFieldParser($path, [Text.Encoding]::UTF8)
    $parser.TextFieldType = 'Delimited'
    $parser.SetDelimiters(',')
    $parser.HasFieldsEnclosedInQuotes = $true
    $header = $parser.ReadFields()
    $map = @{}
    for ($i = 0; $i -lt $header.Length; $i++) { $map[$header[$i]] = $i }
    return @{ Parser = $parser; Map = $map; Name = $name }
}

# Index of whichever candidate column name this export uses; -1 if optional and absent.
function Get-ColumnIndex($table, [string[]]$candidates, [bool]$optional = $false) {
    foreach ($candidate in $candidates) {
        if ($table.Map.ContainsKey($candidate)) { return $table.Map[$candidate] }
    }
    if ($optional) { return -1 }
    throw "$($table.Name).csv has none of the columns $($candidates -join ', '). It has: $($table.Map.Keys -join ', ')"
}

function ConvertTo-Int($value) {
    $n = 0.0
    if ([double]::TryParse([string]$value, [Globalization.NumberStyles]::Float, $invariant, [ref]$n)) {
        if ($n -gt 2000000000 -or $n -lt -2000000000) { return 0 }
        return [int][math]::Truncate($n)
    }
    return 0
}

# --- Professions -----------------------------------------------------------
$professions = @{}   # skill line ID -> name
$parentOf = @{}      # expansion-specific child line -> base profession
$t = Open-Table 'SkillLine' $true
$cId = Get-ColumnIndex $t @('ID')
$cName = Get-ColumnIndex $t @('DisplayName_lang', 'DisplayName')
$cCat = Get-ColumnIndex $t @('CategoryID')
$cParent = Get-ColumnIndex $t @('ParentSkillLineID') $true
while (-not $t.Parser.EndOfData) {
    $f = $t.Parser.ReadFields()
    $id = ConvertTo-Int $f[$cId]
    $parent = 0
    if ($cParent -ge 0) { $parent = ConvertTo-Int $f[$cParent] }
    if ($parent -ne 0 -and $parent -ne $id) {
        $parentOf[$id] = $parent
    } elseif (($professionCategories -contains (ConvertTo-Int $f[$cCat])) -and $f[$cName] -notmatch 'DNT|Test') {
        $professions[$id] = $f[$cName]
    }
}
$t.Parser.Close()

# --- Reagents per spell ----------------------------------------------------
$reagents = @{}      # spell -> list of @(item, count)
$t = Open-Table 'SpellReagents' $true
$cSpell = Get-ColumnIndex $t @('SpellID')
$cItems = @(); $cCounts = @()
for ($i = 0; $i -lt 8; $i++) {
    $cItems += Get-ColumnIndex $t @("Reagent_$i", "Reagent[$i]")
    $cCounts += Get-ColumnIndex $t @("ReagentCount_$i", "ReagentCount[$i]")
}
while (-not $t.Parser.EndOfData) {
    $f = $t.Parser.ReadFields()
    $list = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt 8; $i++) {
        $item = ConvertTo-Int $f[$cItems[$i]]
        $count = ConvertTo-Int $f[$cCounts[$i]]
        if ($item -gt 0 -and $count -gt 0) { [void]$list.Add(@($item, $count)) }
    }
    if ($list.Count -gt 0) { $reagents[(ConvertTo-Int $f[$cSpell])] = $list }
}
$t.Parser.Close()
if ($reagents.Count -eq 0) { throw 'SpellReagents.csv produced no reagent lists.' }

# --- Recipes per profession -------------------------------------------------
$byProfession = @{}  # profession -> (spell -> skill needed)
$t = Open-Table 'SkillLineAbility' $true
$cLine = Get-ColumnIndex $t @('SkillLine')
$cSpell = Get-ColumnIndex $t @('Spell')
$cSkill = Get-ColumnIndex $t @('TrivialSkillLineRankLow', 'MinSkillLineRank')
while (-not $t.Parser.EndOfData) {
    $f = $t.Parser.ReadFields()
    $line = ConvertTo-Int $f[$cLine]
    if ($parentOf.ContainsKey($line)) { $line = $parentOf[$line] }
    $spell = ConvertTo-Int $f[$cSpell]
    if ($professions.ContainsKey($line) -and $reagents.ContainsKey($spell)) {
        if (-not $byProfession.ContainsKey($line)) { $byProfession[$line] = @{} }
        if (-not $byProfession[$line].ContainsKey($spell)) {
            $byProfession[$line][$spell] = ConvertTo-Int $f[$cSkill]
        }
    }
}
$t.Parser.Close()

$wanted = @{}        # every recipe spell, to skip the rest of the big tables quickly
foreach ($line in $byProfession.Keys) { foreach ($spell in $byProfession[$line].Keys) { $wanted[$spell] = $true } }
if ($wanted.Count -eq 0) { throw 'no recipes found: the tables did not join. Nothing was written.' }

# --- Product per spell -------------------------------------------------------
$products = @{}      # spell -> @(item, quantity)
$t = Open-Table 'SpellEffect' $true
$cSpell = Get-ColumnIndex $t @('SpellID')
$cEffect = Get-ColumnIndex $t @('Effect')
$cItem = Get-ColumnIndex $t @('EffectItemType')
$cBase = Get-ColumnIndex $t @('EffectBasePoints', 'EffectBasePointsF')
$cDie = Get-ColumnIndex $t @('EffectDieSides') $true
while (-not $t.Parser.EndOfData) {
    $f = $t.Parser.ReadFields()
    $spell = ConvertTo-Int $f[$cSpell]
    if ($wanted.ContainsKey($spell) -and -not $products.ContainsKey($spell)) {
        $item = ConvertTo-Int $f[$cItem]
        if ($item -gt 0 -and ($createItemEffects -contains (ConvertTo-Int $f[$cEffect]))) {
            $base = ConvertTo-Int $f[$cBase]
            $die = 0; if ($cDie -ge 0) { $die = ConvertTo-Int $f[$cDie] }
            # Quantity rolls base+1 .. base+die when die > 0, otherwise it is base.
            $qty = [double]$base
            if ($die -gt 0) { $qty = $base + (1 + $die) / 2.0 }
            if ($qty -lt 1) { $qty = 1.0 }
            $products[$spell] = @($item, $qty)
        }
    }
}
$t.Parser.Close()

# --- Names (comments only) and cooldowns ------------------------------------
$spellNames = @{}
$t = Open-Table 'SpellName' $true
$cId = Get-ColumnIndex $t @('ID')
$cName = Get-ColumnIndex $t @('Name_lang', 'Name')
while (-not $t.Parser.EndOfData) {
    $f = $t.Parser.ReadFields()
    $id = ConvertTo-Int $f[$cId]
    if ($wanted.ContainsKey($id)) { $spellNames[$id] = $f[$cName] }
}
$t.Parser.Close()

$longCooldown = @{}
$t = Open-Table 'SpellCooldowns' $false
if ($t) {
    $cSpell = Get-ColumnIndex $t @('SpellID')
    $cRec = Get-ColumnIndex $t @('RecoveryTime') $true
    $cCatRec = Get-ColumnIndex $t @('CategoryRecoveryTime') $true
    while (-not $t.Parser.EndOfData) {
        $f = $t.Parser.ReadFields()
        $spell = ConvertTo-Int $f[$cSpell]
        if ($wanted.ContainsKey($spell)) {
            $long = $false
            if ($cRec -ge 0 -and (ConvertTo-Int $f[$cRec]) -ge $cooldownMs) { $long = $true }
            if ($cCatRec -ge 0 -and (ConvertTo-Int $f[$cCatRec]) -ge $cooldownMs) { $long = $true }
            if ($long) { $longCooldown[$spell] = $true }
        }
    }
    $t.Parser.Close()
}

# --- Vendor prices (optional) ---------------------------------------------------
# data_vendor.lua lists which reagents vendors sell. With ItemSparse.csv present,
# their real buy prices are taken from the client instead of the hand-written ones.
$vendorBuy = @{}
$vendorSell = @{}    # product item -> what a vendor pays for one
$t = Open-Table 'ItemSparse' $false
if ($t) {
    $vendorIds = @{}
    $vendorLua = [IO.File]::ReadAllText((Join-Path (Split-Path -Parent $here) 'data_vendor.lua'))
    foreach ($m in [regex]::Matches($vendorLua, '\[(\d+)\]\s*=')) { $vendorIds[[int]$m.Groups[1].Value] = $true }
    $cId = Get-ColumnIndex $t @('ID')
    $cBuy = Get-ColumnIndex $t @('BuyPrice')
    $cSell = Get-ColumnIndex $t @('SellPrice') $true
    $productIds = @{}
    foreach ($p in $products.Values) { $productIds[[int]$p[0]] = $true }
    $cStack = Get-ColumnIndex $t @('VendorStackCount') $true
    while (-not $t.Parser.EndOfData) {
        $f = $t.Parser.ReadFields()
        $id = ConvertTo-Int $f[$cId]
        if ($cSell -ge 0 -and $productIds.ContainsKey($id)) {
            $sell = ConvertTo-Int $f[$cSell]
            if ($sell -gt 0) { $vendorSell[$id] = $sell }
        }
        if ($vendorIds.ContainsKey($id)) {
            $price = ConvertTo-Int $f[$cBuy]
            $stack = 1
            if ($cStack -ge 0) { $stack = [math]::Max(1, (ConvertTo-Int $f[$cStack])) }
            if ($price -gt 0) { $vendorBuy[$id] = $price / [double]$stack }
        }
    }
    $t.Parser.Close()
    Write-Output "vendor prices: $($vendorBuy.Count) of $($vendorIds.Count) found in ItemSparse"
    Write-Output "vendor sell prices: $($vendorSell.Count) of $($productIds.Count) products"
}

# --- Write ---------------------------------------------------------------------
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('-- Slopcraft: bundled recipe database.')
$lines.Add('-- GENERATED by tools/gen_recipes.ps1 from client data tables. Do not edit by hand.')
$lines.Add('')
$lines.Add('local _, ns = ...')
$lines.Add('')
$lines.Add('ns.RECIPES = {')
$total = 0
foreach ($line in ($byProfession.Keys | Sort-Object { $professions[$_] })) {
    $name = $professions[$line].Replace('\', '\\').Replace('"', '\"')
    $lines.Add("    [$line] = { name = `"$name`", recipes = {")
    $spells = $byProfession[$line]
    foreach ($spell in ($spells.Keys | Sort-Object { $spells[$_] }, { $_ })) {
        $parts = New-Object System.Collections.Generic.List[string]
        $parts.Add("spell = $spell")
        if ($products.ContainsKey($spell)) {
            $parts.Add("item = $($products[$spell][0])")
            $parts.Add('qty = ' + ([double]$products[$spell][1]).ToString('0.##', $invariant))
        }
        $parts.Add("skill = $($spells[$spell])")
        if ($longCooldown.ContainsKey($spell)) { $parts.Add('cd = true') }
        $listed = ($reagents[$spell] | ForEach-Object { '{' + $_[0] + ', ' + $_[1] + '}' }) -join ', '
        $parts.Add("reagents = { $listed }")
        $comment = ''
        if ($spellNames.ContainsKey($spell)) { $comment = $spellNames[$spell] -replace '[\r\n]+', ' ' }
        $lines.Add('        { ' + ($parts -join ', ') + " }, -- $comment")
        $total++
    }
    $lines.Add('    } },')
    Write-Output "$($professions[$line]): $($spells.Count) recipes"
}
$lines.Add('}')
$lines.Add('')
$lines.Add('-- Per-expansion child skill lines the game may report, mapped to the profession above.')
$lines.Add('ns.PROFESSION_PARENT = {')
foreach ($child in ($parentOf.Keys | Sort-Object)) {
    if ($byProfession.ContainsKey($parentOf[$child])) { $lines.Add("    [$child] = $($parentOf[$child]),") }
}
$lines.Add('}')
$lines.Add('')
$lines.Add('-- Vendor buy price per unit in copper, from the client item table (empty without ItemSparse.csv).')
$lines.Add('ns.VENDOR_BUY = {')
foreach ($id in ($vendorBuy.Keys | Sort-Object)) {
    $lines.Add("    [$id] = " + ([double]$vendorBuy[$id]).ToString('0.##', $invariant) + ',')
}
$lines.Add('}')
$lines.Add('')
$lines.Add('-- What a vendor pays for one unit of each recipe product, in copper.')
$lines.Add('ns.VENDOR_SELL = {')
foreach ($id in ($vendorSell.Keys | Sort-Object)) { $lines.Add("    [$id] = $($vendorSell[$id]),") }
$lines.Add('}')

[IO.File]::WriteAllText($out, (($lines -join "`n") + "`n"), (New-Object Text.UTF8Encoding($false)))
Write-Output "wrote $total recipes to $out"
