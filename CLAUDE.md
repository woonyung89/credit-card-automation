# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

This is an **n8n workflow automation project** — there is no application code to build, compile, or unit-test. All logic lives inside JSON workflow files under `workflows/`, which are imported into a self-hosted n8n instance running in Docker. The system processes Malaysian bank credit card statements from Gmail, decrypts password-protected PDFs, extracts data via Gemini AI, writes results to Google Sheets, and sends Telegram notifications.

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

n8n UI: `http://localhost:5678` — import each workflow via **Workflows > Import from file**.

## Workflow Files

| File | ID | Active | Purpose |
|------|----|--------|---------|
| `credit_card_statement_parser.json` | `ZjSN4ATw1Q8-d8YPqpA_n` | true | Main pipeline: Gmail → decrypt → AI → Sheets → Telegram |
| `credit_card_payment_due_reminder.json` | `iL6ekNhxJtVi3IyH` | true | Daily 9 AM: alert if payment due today or in 2 days |
| `credit_card_statement_missing_alert.json` | `xobJ1nTvlhzIZGh6` | true | Daily 10 AM: alert if latest statement is > 1 month + 5 days old |
| `credit_card_summary.json` | `BC8dPowwgK2MZrxc` | **false** | Telegram command bot (`/utilization`, `/cashback`, `/spending`) — currently disabled |

## Main Workflow Architecture (`credit_card_statement_parser.json`)

```
Gmail Trigger (hourly)
  → Code in JavaScript (filter: stop after first PDF attachment)
    → If1 (has PDF?)
      → Edit Fields → Split Out → Merge (attach email metadata to each attachment)
        → If (from self / without password?)
          → [with password]    → AI parser   (bank emails: qpdf decrypt then parse)
          → [without password] → AI parser   (self-sent: skip decryption)
            → structure AI json (strip markdown fences, iterate parsed.credit_cards[])
              ├─► Append or update row in sheet  ("latest", upsert by card_last4)
              ├─► Append row in sheet            ("history", append-only)
              ├─► flatten transactions → Append transactions to sheet
              └─► Merge1 → Send a document (Telegram: decrypted PDF + caption)
```

## Key Implementation Details

**PDF decryption**: The `with password` node runs `qpdf --password=<pw> --decrypt /tmp/input_encrypted.pdf /tmp/output_decrypted.pdf` via `execSync` from Node's `child_process`. PDFs are read from n8n's binary filesystem at `/home/node/.n8n/storage/<uuid>` (paths carry the prefix `filesystem-v2:`). The Docker image installs `qpdf` via `apk` on top of `node:22-alpine`.

**Password map**: The `with password` node reads passwords from environment variables by matching the sender email:

| Bank | Sender | Env var | Password format |
|------|--------|---------|----------------|
| Maybank | `m2u@bills.maybank2u.com.my` | `MAYBANK_PASSWORD` | DOB `DDMmmYYYY` |
| Affin | `affinstmt@affingroup.com` | `AFFIN_PASSWORD` | DOB `DDMmmYYYY` |
| Public Bank | `cardstmt@publicbank.com.my`, `ebkg@publicbank.com.my` | `PUBLIC_BANK_PASSWORD` | DOB `DDMMMYYYY` (uppercase) |
| OCBC | `estatement@ocbc.com` | `OCBC_PASSWORD` | NRIC last4 + DOB |
| RHB | `rhb@stmts.rhbgroup.com` | `RHB_PASSWORD` | NRIC last4 + DDMMYYYY |
| AEON | `estatement@aeonrewards.com.my` | `AEON_PASSWORD` | NRIC last 6 digits |

**AI parsing**: The `AI parser` node calls `gemini-2.5-flash` directly via HTTPS (`https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent`), sending the PDF as base64 inline data. `GEMINI_API_KEY` is read via `$env.GEMINI_API_KEY` — requires `N8N_BLOCK_ENV_ACCESS_IN_NODE=false` (set in `docker-compose.yml`).

**Gemini response parsing**: The `structure AI json` node strips markdown fences and parses the JSON. It handles multi-card responses by iterating `parsed.credit_cards[]`. Binary data (the decrypted PDF) is passed through all nodes so it can be sent via Telegram at the end.

**Telegram bot state** (in `credit_card_summary.json`): The `Get Telegram Updates` node uses `$getWorkflowStaticData('global')` to persist the polling `offset` and `lastChatId` across executions — n8n static data survives workflow re-activations.

## Google Sheets Structure

Document ID: `1FPmQdcWpElmRjI8hSH2YunKCS3KH2cH8xactHJ1okfo`

| Sheet | gid | Mode | Key |
|-------|-----|------|-----|
| `latest` | 0 | upsert | `card_last4` |
| `history` | 337930629 | append-only | — |
| `transactions` | — | append-only, dedup by `statement_date+bank+card_last4` | — |

Columns for `latest`/`history`: `statement_date`, `payment_due_date`, `bank`, `card_last4`, `network`, `amount_due_myr`, `satement_amount_balance` (**note**: intentional typo — one `t` missing), `cashback_amount`, `credit_limit`

## Sanitization Convention

The committed workflow JSON has all secrets replaced with `<PLACEHOLDER>` strings (e.g. `<DOB_DDMMMYYYY>`, `<NRIC_LAST4_DOB>`). Raw n8n exports with embedded credentials must **not** be committed — they go to `workflows/*_raw.json`, which is gitignored.

When editing and re-exporting the workflow, sanitize before committing:
- Replace all password values in the `with password` node's `passwordMap` with their `<PLACEHOLDER>` equivalents
- Remove or genericize any credential IDs that may be embedded

## docker-compose Environment Flags

Two flags in `docker-compose.yml` are critical to the workflow's Code nodes:
- `NODE_FUNCTION_ALLOW_BUILTIN=*` — allows `require('child_process')`, `require('fs')`, etc.
- `N8N_BLOCK_ENV_ACCESS_IN_NODE=false` — allows `$env.GEMINI_API_KEY` access inside Code nodes
