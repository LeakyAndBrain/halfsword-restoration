param([Parameter(Mandatory)][string]$BasePak)
$ErrorActionPreference = 'Stop'
$diag = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$tools = Join-Path $diag 'halfsword-ominous-integration-2026-10-20/tools'
[void][Reflection.Assembly]::LoadFrom((Join-Path $tools 'UAssetAPI-v1.1.0/UAssetAPI.dll'))
$repak = Join-Path $tools 'repak_cli-x86_64-pc-windows-msvc/repak.exe'
$prior = Join-Path $diag 'halfsword-purgatory-rules-2026-11-21'
foreach ($file in @('build-patch.ps1','build-abyss.ps1')) {
    $tree = [Management.Automation.Language.Parser]::ParseFile((Join-Path $prior $file),[ref]$null,[ref]$null)
    foreach ($fn in $tree.EndBlock.Statements | Where-Object Name -CIn @(
        'Load-Asset','Index-Of','Assert','Read-Script','Expr','Ptr','Read-Variable','MathCall','Emit','PatchBytes','WriteFunction'
    )) {
        $helperText = $fn.Extent.Text
        if ($fn.Name -eq 'Read-Script') {
            # UAssetAPI 1.1 undercounts this graph's native offsets by four near
            # the end. Preserve the original bytecode and validate the native
            # offsets against existing jumps below.
            $helperText = $helperText.Replace('$vm -eq $mem -and', '$vm -eq ($mem-4) -and')
        }
        . ([scriptblock]::Create($helperText))
    }
}

Assert ((Get-FileHash -LiteralPath $BasePak).Hash -ceq '51E19E863A6731C70AB3FC893155E2B380276D741A820FA17FEE4E0184F819CD') 'Active Death Loop and Seer archive has changed'
$stage = Join-Path $PSScriptRoot 'package-files'
$verifyDir = Join-Path $PSScriptRoot 'verify-files'
$relative = 'HalfswordUE5/Content/Character/Blueprints/Willie_BP.uasset'
$assetPath = Join-Path $stage $relative
$pkg = Join-Path $PSScriptRoot 'ZZZ_Brain_DeathLoop_Seer_26737211_P.pak'
& $repak unpack -f -q -o $stage $BasePak
Assert ($LASTEXITCODE -eq 0) 'Could not extract the active archive'

$a = Load-Asset $assetPath
$stock = Load-Asset (Join-Path $diag 'halfsword-structure-scout-2026-11-30/main-7/Willie_BP.uasset')
$name = 'ExecuteUbergraph_Willie_BP'
$script = Read-Script $a $name
$stockGraph = $stock.Exports[(Index-Of $stock $name $false)-1]
Assert ([Convert]::ToHexString($script.exp.Data) -ceq [Convert]::ToHexString($stockGraph.Data)) 'Effective body graph differs from current stock'

$offsetBias = 4
$start = 745135
$call = 745452
$resume = 745660 + $offsetBias
$tailStart = [uint32]($script.mem-1)
Assert ($script.ops[[string]$start].expression.PushingAddress -eq 746485) 'Native other-body entry moved'
Assert ($script.ops['744823'].expression.CodeOffset -eq ($start+$offsetBias) -and
    $script.ops['746476'].expression.CodeOffset -eq $resume) 'Native offsets do not match the parsed contact route'
Assert ($script.ops[[string]($tailStart-$offsetBias)].expression.GetType().Name -ceq 'EX_EndOfScript') 'Expected terminal marker'
$hit = $script.ops[[string]$call].expression
$originalCallSize = $hit.ContextExpression.GetSize($a)
Assert ($hit.GetType().Name -ceq 'EX_Context' -and $hit.ContextExpression.VirtualFunctionName.ToString() -ceq 'Deal Complex Damage' -and
    $hit.ContextExpression.Parameters[9].Value -eq 0 -and $hit.Offset -eq $originalCallSize) 'Other-body damage signature changed'
$owner = Index-Of $a 'Willie_BP_C' $false
function Variable([string]$property) { Read-Variable InstanceVariable (Ptr $property $owner) }
function Number([double]$number) { Expr DoubleConst @{Value=$number} }
function Rate([string]$property) {
    MathCall MapRangeClamped @((Variable $property),(Number 0),(Number 1),(Number 1),(Number 2))
}
function BoneContains([string]$fragment) {
    $bone = MathCall Conv_NameToString @((Variable 'Body Hit Bone Name'))
    $term = Expr StringConst @{Value=$fragment}
    MathCall Contains @($bone,$term,(Expr False @{}),(Expr False @{}))
}

# Preserve the game's existing impulse gate, interface cast and side effects.
# Exclusions execute the exact original zero-rigidity call.
$clonedGate = @(foreach ($offset in $script.ops.Keys) {
    if ([int]$offset -ge $start -and [int]$offset -lt $call) { $script.ops[$offset].expression }
})
$held = MathCall EqualEqual_ObjectObject @((Variable 'Grabbed By Willie'),(Variable 'Other Actor'))
$lowerLeg = MathCall BooleanOR @((BoneContains 'foot'),(BoneContains 'calf'))
$skip = MathCall BooleanOR @($lowerLeg,$held)
$branch = Expr JumpIfNot @{BooleanExpression=$skip}
$excluded = Expr Jump @{CodeOffset=($call+$offsetBias)}
$branch.CodeOffset = [uint32]($tailStart + $branch.GetSize($a) + $excluded.GetSize($a))
foreach ($op in $clonedGate) { $branch.CodeOffset += [uint32]$op.GetSize($a) }
$hit.ContextExpression.Parameters[9] = MathCall Multiply_DoubleDouble @((Rate 'Fallen Rate'),(Rate 'Free Fall Rate'))
$hit.Offset = $hit.ContextExpression.GetSize($a)
$tail = $clonedGate + @($branch,$excluded,$hit,(Expr Jump @{CodeOffset=$resume}))

[byte[]]$original = $script.exp.Data.Clone()
$anchor = $script.ops[[string]$start]
PatchBytes $script $anchor (Emit @((Expr Jump @{CodeOffset=$tailStart}))) $original
$append = Emit $tail
$extraMemory = 0
foreach ($op in $tail) { $extraMemory += $op.GetSize($a) }
$terminator = $script.start + $script.disk - 1
$code = [byte[]]($script.exp.Data[$script.start..($terminator-1)] + $append + $original[$terminator])
WriteFunction $script @{Memory=$script.mem+$extraMemory;Bytes=$code} $null

# The old asset is still needed as a byte-for-byte comparison for every export.
$baselineDir = Join-Path $PSScriptRoot 'baseline'
& $repak unpack -f -q -o $baselineDir -i $relative -i ($relative -replace '\.uasset$','.uexp') $BasePak
Assert ($LASTEXITCODE -eq 0) 'Could not extract the rollback comparison asset'
$a.Write($assetPath)
$reopened = Load-Asset $assetPath
$unmodified = Load-Asset (Join-Path $baselineDir $relative)
Assert ($reopened.Exports.Count -eq $unmodified.Exports.Count -and $reopened.Exports.Count -eq $a.Exports.Count) 'Export table drift'
for ($i=0; $i -lt $reopened.Exports.Count; $i++) {
    $export = $reopened.Exports[$i]
    $exportName = $export.ObjectName.ToString()
    $expect = if ($exportName -ceq $name) { $a.Exports[$i] } else { $unmodified.Exports[$i] }
    Assert ([Convert]::ToHexString($export.Data) -ceq [Convert]::ToHexString($expect.Data)) "Unexpected export change in $exportName"
}
$readback = Read-Script $reopened $name
Assert ($readback.ops[[string]$start].expression.CodeOffset -eq $tailStart -and
    $readback.ops[[string]$call].expression.ContextExpression.Parameters[9].Value -eq 0 -and
    $readback.ops[[string]($branch.CodeOffset-$offsetBias)].expression.ContextExpression.Parameters[9].GetType().Name -ceq 'EX_CallMath') 'Body-hit redirect failed readback'

& $repak pack -q $stage $pkg
Assert ($LASTEXITCODE -eq 0) 'Could not pack the combined archive'
$expected = @(& $repak list $BasePak | Sort-Object)
$actual = @(& $repak list $pkg | Sort-Object)
Assert ($expected.Count -eq 8 -and !(Compare-Object $expected $actual)) 'Pack entry set changed'
& $repak unpack -f -q -o $verifyDir $pkg
Assert ($LASTEXITCODE -eq 0) 'Could not reopen the combined archive'
& $repak unpack -f -q -o $baselineDir $BasePak
Assert ($LASTEXITCODE -eq 0) 'Could not reopen the prior archive'
$changed = @(foreach ($entry in $expected) {
    $stagedHash = (Get-FileHash -LiteralPath (Join-Path $stage $entry)).Hash
    Assert ($stagedHash -ceq (Get-FileHash -LiteralPath (Join-Path $verifyDir $entry)).Hash) "Pack roundtrip differs for $entry"
    if ($stagedHash -cne (Get-FileHash -LiteralPath (Join-Path $baselineDir $entry)).Hash) { $entry }
})
Assert ($changed.Count -eq 2 -and $changed -contains $relative -and $changed -contains ($relative -replace '\.uasset$','.uexp')) 'Unexpected archive entries changed'
Write-Output "Restored native body-hit rigidity at $($call+$offsetBias) with redirect at $($start+$offsetBias). The other six archive entries match the active archive."
Get-FileHash -LiteralPath $pkg
