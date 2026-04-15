# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

This is an **n8n workflow automation project** — there is no application code to build, compile, or unit-test. All logic lives inside `workflows/credit_card_statement_parser.json`, which is imported into a self-hosted n8n instance running in Docker. The workflow processes Malaysian bank credit card statements from Gmail, decrypts password-protected PDFs, extracts data via Gemini AI, writes results to Google Sheets, and sends Telegram notifications.

## Running the Stack

```bash
# First-time setup
cp secrets.env.example secrets.env
# Fill in secrets.env with actual values, then:
docker-compose up -d          # start n8n at http://localhost:5678
docker-compose down           # stop
docker-compose logs -f n8n    # tail logs
docker-compose up -d --build  # rebuild image (e.g. after Dockerfile change)
```

n8n UI: `http://localhost:5678` — import the workflow via **Workflows > Import from file**.

## Workflow Architecture

The workflow has three independent trigger paths:

### 1. Gmail Trigger (hourly)
```
Gmail Trigger → Code in JavaScript (filter PDFs)
  → If1 (has PDF?)
    → Edit Fields → Split Out → Merge (combine attachment list with email metadata)
      → If (from bank or self-sent?)
        → [with password] → AI parser   (bank emails: decrypt with qpdf then parse)
        → [without password] → AI parser (self-sent: skip decryption)
          → structure AI json (parse Gemini JSON output into per-card items)
            → Append or update row in sheet  ("latest" sheet, upsert by card_last4)
            → Append row in sheet            ("history" sheet, append-only)
            → flatten transactions → Append transactions to sheet
            → Merge1 → Send a document (Telegram: PDF + caption)
```

### 2. Schedule Trigger (daily 10 AM)
```
Schedule Trigger → Get row(s) in sheet ("latest")
  → If2 (statement_date > 1 month + 5 days old?)
    → Send a text message1 (Telegram alert for missing statement)
```

### 3. Poll Telegram Commands (every 5 seconds)
```
Poll Telegram Commands → Get Telegram Updates (polls bot API, tracks offset in static data)
  → If Utilization / If Cashback / If Spending
    → Read Latest for Utilization / Read Latest for Cashback / Read Transactions for Spending
      → Format Utilization / Format Cashback / Format Spending
        → Send Command Reply
```
Commands: `/utilization`, `/cashback`, `/spending`

## Key Implementation Details

**PDF decryption**: The `with password` node runs `qpdf --decrypt` via `execSync` from Node's `child_process`. PDFs are read from n8n's binary filesystem storage at `/home/node/.n8n/storage/<uuid>` (paths use the prefix `filesystem-v2:`). The Docker image installs `qpdf` via `apk`.

**AI parsing**: The `AI parser` node calls `gemini-2.5-flash` directly via HTTPS (not via n8n's HTTP node), sending the PDF as base64 inline data. The prompt requests a specific JSON schema. `GEMINI_API_KEY` is read via `$env.GEMINI_API_KEY` — this requires `N8N_BLOCK_ENV_ACCESS_IN_NODE=false` (set in `docker-compose.yml`).

**Gemini response parsing**: The `structure AI json` node strips markdown fences and parses the JSON. It handles multi-card responses by iterating `parsed.credit_cards[]`. Binary data (the decrypted PDF) is passed through all nodes so it can be sent via Telegram at the end.

**Telegram bot state**: The `Get Telegram Updates` node uses `$getWorkflowStaticData('global')` to persist the polling `offset` and `lastChatId` across executions — n8n static data survives workflow re-activations.

**Google Sheets columns**: `statement_date`, `payment_due_date`, `bank`, `card_last4`, `network`, `amount_due_myr`, `satement_amount_balance` (note: typo — one 't' missing), `cashback_amount`, `credit_limit`. The `latest` sheet upserts by `card_last4`; `history` is append-only.

## Sanitization Convention

The committed workflow JSON has all secrets replaced with `<PLACEHOLDER>` strings (e.g. `<DOB_DDMMMYYYY>`, `<NRIC_LAST4_DOB>`). Raw n8n exports with embedded credentials must **not** be committed — they go to `workflows/*_raw.json`, which is gitignored.

When editing and re-exporting the workflow, sanitize before committing:
- Replace all password values in the `with password` node's `passwordMap` with their `<PLACEHOLDER>` equivalents
- Remove or genericize any credential IDs that may be embedded

## docker-compose Environment Flags

Two flags in `docker-compose.yml` are critical to the workflow's Code nodes:
- `NODE_FUNCTION_ALLOW_BUILTIN=*` — allows `require('child_process')`, `require('fs')`, etc.
- `N8N_BLOCK_ENV_ACCESS_IN_NODE=false` — allows `$env.GEMINI_API_KEY` access inside Code nodes
