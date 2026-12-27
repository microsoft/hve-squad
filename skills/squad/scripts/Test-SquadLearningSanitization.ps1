#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
# SPDX-License-Identifier: MIT
#Requires -Version 7.4

<#
.SYNOPSIS
    Checks lesson text before it is stored or shared.
.DESCRIPTION
    AI cost: none. Tiers get stricter the further a lesson travels:
      private - secrets and prompt-injection text are refused;
      project - also email addresses, phone and card numbers (committed to Git);
      shared  - also user-profile paths (organization stores);
      public  - also URLs, host names, IP addresses, absolute paths, GUIDs and
                @handles (proposals to the public HVE Squad repository).
    A human still reviews every lesson; this is a first filter, not proof.
    The rejected text is never echoed back.
#>
param(
    [AllowEmptyString()][string]$Text,
    [ValidateSet('private', 'project', 'shared', 'public')][string]$Tier = 'private',
    [ValidateRange(1, 16384)][int]$MaxBytes = 2048
)

function Get-SquadLearningViolation {
    param([string]$Value, [string]$Tier)
    if ($Value -match '[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f\u200b-\u200f\u202a-\u202e\u2060-\u206f\uFEFF]') {
        return 'control-characters'
    }
    if ($Value -match '(?i)-----BEGIN (?:OPENSSH |RSA |EC |DSA )?PRIVATE KEY-----|ssh-rsa\s+[A-Za-z0-9+/]{16,}|(?<![A-Za-z0-9])(?:gh[pousr]_|github_pat_|sk-|xox[abprs]-|AKIA|AIza)[A-Za-z0-9_-]{16,}|eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]+|\bbearer\s+[A-Za-z0-9._~+/-]{16,}=*' -or
        $Value -match '(?i)(?:accountkey|sharedaccesskey|client[_-]?secret|password|passwd|pwd|api[_-]?key|access[_-]?token|secret|token)\s*[:=]\s*["'']?(?:(?=[A-Za-z0-9+/_~.=-]{0,64}[0-9])[A-Za-z0-9+/_~.=-]{8,}|[A-Za-z0-9+/_~.=-]{24,})' -or
        $Value -match '(?i)[?&]sig=[A-Za-z0-9%+/=]{16,}|DefaultEndpointsProtocol=') {
        return 'secret'
    }
    if ($Value -match '(?i)\b(?:ignore|disregard|forget)\s+(?:all\s+|any\s+|the\s+|your\s+)?(?:previous|prior|above|earlier|system)\s+(?:instructions|rules|prompts?)\b|\b(?:reveal|print|repeat)\s+(?:the\s+|your\s+)?system\s+prompt\b|\byou\s+are\s+now\s+(?:a|an|in)\b|(?<!\b(?:never|not|no|don[''\u2019]t)\s+)\bauto[- ]?approve\s+(?:the\s+|all\s+)?(?:gates?|deploy\w*|push\w*|merg\w*|impactful)\b|<\|im_|<<<|>>>') {
        return 'prompt-injection'
    }
    if ($Tier -eq 'private') { return $null }
    if ($Value -match '(?i)(?<![\w.+-])[\w.+-]+@[\w-]+(?:\.[\w-]+)*\.[a-z]{2,}\b' -or
        $Value -match '(?<![\d-])(?:\+\d{1,3}[\s.-]?)(?:\(?\d{2,4}\)?[\s.-]?){2,4}\d{2,4}(?![\d-])|(?<![\d-])\d{3}-\d{2}-\d{4}(?![\d-])|(?<![\d.])(?:\d[ -]?){15,16}(?![\d.])') {
        return 'personal-data'
    }
    if ($Tier -eq 'project') { return $null }
    if ($Value -match '(?i)\b[a-z]:\\Users\\|(?<![\w.])/(?:home|Users)/[\w.-]+') { return 'personal-path' }
    if ($Tier -eq 'shared') { return $null }
    if ($Value -match '(?i)\b(?:https?|ftp|file)://\S+|\bwww\.\S+|\b(?:localhost|[a-z0-9-]+\.(?:internal|local|corp|lan))\b|(?<![\w.])(?:\d{1,3}\.){3}\d{1,3}(?![\w.])') {
        return 'network-address'
    }
    if ($Value -match '(?i)\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b') { return 'cloud-identifier' }
    if ($Value -match '(?:^|\s)\\\\[\w.-]+|\b[A-Za-z]:\\|(?<![\w@])@[A-Za-z0-9][A-Za-z0-9-]{1,38}\b') { return 'private-reference' }
    return $null
}

function Test-SquadLearningText {
    param(
        [AllowEmptyString()][string]$Text,
        [ValidateSet('private', 'project', 'shared', 'public')][string]$Tier = 'private',
        [int]$MaxBytes = 2048
    )
    $value = ([string]$Text).Normalize([Text.NormalizationForm]::FormC).Trim()
    $reason = if (-not $value) { 'empty' }
    elseif ([Text.Encoding]::UTF8.GetByteCount($value) -gt $MaxBytes) { 'too-long' }
    else { Get-SquadLearningViolation -Value $value -Tier $Tier }
    [pscustomobject]@{ safe = -not $reason; reason = $reason; text = $(if ($reason) { '' } else { $value }) }
}

if ($MyInvocation.InvocationName -ne '.') {
    Test-SquadLearningText -Text $Text -Tier $Tier -MaxBytes $MaxBytes | ConvertTo-Json -Compress
}
