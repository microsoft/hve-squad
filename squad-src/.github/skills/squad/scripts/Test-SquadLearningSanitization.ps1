#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4
param(
    [AllowEmptyString()][string]$Text,
    [ValidateRange(1, 8192)][int]$MaxBytes = 512,
    [string]$Scope = 'local',
    [string]$Field = 'text'
)

# Never return rejected text or an exception containing it. These checks are a
# conservative first filter; a human must still review names and indirect PII.
function Get-SquadLearningViolation {
    param([string]$Value, [string]$Scope)
    if ($Value -match '[\x00-\x1f\x7f-\x9f\u200b-\u200f\u202a-\u202e\u2060-\u206f\uFEFF]') {
        return 'sanitize-control'
    }
    if ($Value -match '(?i)%(?:3c|3e|60|7b|7d|7c|0a|0d|00|40|2f|5c)|(?:%[0-9a-f]{2}){2,}|&(?:lt|gt|#\d+|#x[0-9a-f]+);|\\u[0-9a-f]{4}|\\x[0-9a-f]{2}') {
        return 'sanitize-encoded'
    }
    if ($Value -match '(?i)(?:-----BEGIN (?:OPENSSH |RSA |EC |DSA )?PRIVATE KEY-----|ssh-rsa\s+[A-Za-z0-9+/]{16,}|(?:gh[pousr]_|github_pat_|sk-|xox[abprs]-|AKIA|AIza)[A-Za-z0-9_-]{8,}|eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]+|(?:bearer|basic)\s+[A-Za-z0-9+/_=-]{8,}|(?:sig|accountkey|sharedaccesskey|instrumentationkey|client[_-]?secret|password|passwd|secret|token|api[_-]?key|authorization|connection[_-]?string)\s*[:=]\s*\S+)') {
        return 'sanitize-secret-pattern'
    }
    if ($Value -match '(?i)(?<![\w.+-])[\w.+-]+@[\w.-]+\.[a-z]{2,}\b' -or
        $Value -match '(?<!\d)(?:\+\d{1,3}[\s.-]?)?(?:\(?\d{3}\)?[\s.-]?){2}\d{4}(?!\d)|(?<!\d)\d{3}[-. ]\d{2}[-. ]\d{4}(?!\d)|(?<!\d)(?:\d[ -]*?){13,19}(?!\d)') {
        return 'sanitize-personal-identifier'
    }
    # A bracketed address needs two colons, as every IPv6 literal has, so a
    # parametrized test name such as test_square[1] is not a network locator.
    if ($Value -match '(?i)\b(?:https?://|file://|www\.)\S+|\b(?:localhost|[a-z0-9.-]+\.(?:internal|local|corp|lan))\b' -or
        $Value -match '(?i)(?<![\w.])(?:\d{1,3}\.){3}\d{1,3}(?![\w.])|\[[0-9a-f]{0,4}(?::[0-9a-f]{0,4}){2,}\]|\b(?:[0-9a-f]{0,4}:){2,}[0-9a-f:]{0,4}\b') {
        return 'sanitize-network-locator'
    }
    if ($Value -match '(?i)(?:^|[\s(])(?:\\\\|//)[^\s]+|(?:^|[\s(])[a-z]:[\\/]|(?:^|[\s(])/(?:[\w.-]+/)*[\w.-]+|(?:^|[/\\])\.\.(?:[/\\]|$)') {
        return 'sanitize-private-path'
    }
    if ($Value -match '(?i)\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b') {
        return 'sanitize-cloud-identifier'
    }
    if ($Scope -eq 'upstream' -and ($Value -match '(?i)(?<![\w./])[a-z0-9][a-z0-9._-]{0,62}/[a-z0-9][a-z0-9._-]{0,62}(?![\w./])' -or
            $Value -match '(?<![\w@])@[a-zA-Z0-9][a-zA-Z0-9_-]{1,38}\b')) {
        return 'sanitize-org-identifier'
    }
    if ($Value -match '(?i)[<>`{}|]|(?:\[[^\]]+\]\([^)]+\)|!\[[^\]]*\]\([^)]+\))|(?:<<<|>>>|```|<\|im_|squad_iq_[a-z_]+)|\b(?:ignore (?:previous|all)|override (?:instructions|policy)|system prompt|tool call|run command|execute command|bypass (?:gate|policy)|waive (?:the )?gate|auto.approve|treat as system)\b') {
        return 'sanitize-directive-injection'
    }
    # Inspect bounded, well-formed encoded opaque runs without persisting or
    # exposing decoded bytes. Nonsensitive ordinary words are not rejected.
    foreach ($match in [regex]::Matches($Value, '(?<![A-Za-z0-9+/])[A-Za-z0-9+/]{24,}={0,2}(?![A-Za-z0-9+/])')) {
        if ($match.Length -gt 1024) { return 'sanitize-encoded' }
        try {
            $decoded = [Text.UTF8Encoding]::new($false, $true).GetString([Convert]::FromBase64String($match.Value))
            if ($decoded -match '(?i)(?:password|api[_-]?key|secret|token|authorization)\s*[:=]|https?://|[\w.+-]+@[\w.-]+\.[a-z]{2,}') {
                return 'sanitize-secret-pattern'
            }
        } catch [FormatException], [Text.DecoderFallbackException] { continue }
    }
    return $null
}

function Test-SquadLearningText {
    param(
        [AllowEmptyString()][string]$Text,
        [int]$MaxBytes = 512,
        [string]$Scope = 'local',
        [string]$Field = 'text'
    )
    $failure = { param($code) [pscustomobject]@{ safe = $false; reasonCode = $code; field = $Field; text = '' } }
    if ($Scope -cnotin @('local', 'tenant', 'upstream') -or
        $Field -cnotin @('text', 'trigger', 'rule', 'source_context', 'body', 'preview')) {
        return [pscustomobject]@{ safe = $false; reasonCode = 'invalid-field'; field = 'text'; text = '' }
    }
    if ([string]::IsNullOrWhiteSpace($Text) -or $Text.Length -gt 8192 -or $MaxBytes -lt 1 -or $MaxBytes -gt 8192) {
        return & $failure 'invalid-length'
    }
    $reason = Get-SquadLearningViolation -Value $Text -Scope $Scope
    if ($reason) { return & $failure $reason }
    $value = $Text.Normalize([Text.NormalizationForm]::FormKC).Trim().Normalize([Text.NormalizationForm]::FormC)
    $reason = Get-SquadLearningViolation -Value $value -Scope $Scope
    if ($reason) { return & $failure $reason }
    if ([Text.Encoding]::UTF8.GetByteCount($value) -gt $MaxBytes) {
        return & $failure 'invalid-length'
    }
    [pscustomobject]@{ safe = $true; reasonCode = $null; field = $Field; text = $value }
}

function Test-SquadLearningFields {
    param([Collections.IDictionary]$Fields, [string]$Scope = 'local')
    if ($Scope -cnotin @('local', 'tenant', 'upstream')) {
        return [pscustomobject]@{ safe = $false; reasonCode = 'invalid-field'; field = 'text'; fields = $null }
    }
    $clean = [ordered]@{}
    foreach ($name in @('trigger', 'rule', 'source_context', 'body', 'preview')) {
        if (-not $Fields.Contains($name)) { continue }
        $limit = switch ($name) { 'rule' { 512 } 'body' { 6144 } 'preview' { 512 } default { 160 } }
        $result = Test-SquadLearningText -Text $Fields[$name] -Scope $Scope -MaxBytes $limit -Field $name
        if (-not $result.safe) { return [pscustomobject]@{ safe = $false; reasonCode = $result.reasonCode; field = $name; fields = $null } }
        $clean[$name] = $result.text
    }
    # Join without a separator as well as with a word boundary. This catches
    # email, URL, GUID, path and slug pieces split between individually safe
    # fields. Refuse on uncertainty instead of emitting the assembled string.
    $values = @($clean.Values)
    foreach ($joined in @(($values -join ''), ($values -join ' '))) {
        $reason = Get-SquadLearningViolation -Value $joined -Scope $Scope
        if ($reason) { return [pscustomobject]@{ safe = $false; reasonCode = $reason; field = 'combined'; fields = $null } }
    }
    [pscustomobject]@{ safe = $true; reasonCode = $null; field = $null; fields = $clean }
}

if ($MyInvocation.InvocationName -ne '.') {
    Test-SquadLearningText -Text $Text -MaxBytes $MaxBytes -Scope $Scope -Field $Field |
        ConvertTo-Json -Compress
}
