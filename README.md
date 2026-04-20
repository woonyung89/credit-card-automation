# Credit Card Statement Automation

Automated pipeline that processes Malaysian bank credit card statements delivered via Gmail, decrypts password-protected PDFs, extracts data using Gemini AI, stores it in Google Sheets, and sends a Telegram notification with the PDF + summary.

## Architecture

```
Gmail (hourly poll)
  └─► Filter PDF attachments
        └─► Decrypt PDF (qpdf)
              ├─ with password    → bank-specific password map
              └─ without password → self-sent emails (no decryption)
                    └─► Gemini 2.5 Flash (AI parser)
                          └─► Google Sheets (latest + history + transactions)
                                └─► Telegram (PDF + caption)

Schedule Trigger (daily 9am)
  └─► Read "latest" sheet
        └─► Alert via Telegram if payment due today or in 2 days

Schedule Trigger (daily 10am)
  └─► Read "latest" sheet
        └─► Alert via Telegram if statement_date > 1 month + 5 days old
```

## Supported Banks

| Bank | Sender Email | Password Format |
|------|-------------|-----------------|
| Maybank | m2u@bills.maybank2u.com.my | DOB: `DDMmmYYYY` |
| Affin | affinstmt@affingroup.com | DOB: `DDMmmYYYY` |
| Public Bank | cardstmt@publicbank.com.my, ebkg@publicbank.com.my | DOB: `DDMMMYYYY` (uppercase) |
| OCBC | estatement@ocbc.com | NRIC last4 + DOB |
| RHB | rhb@stmts.rhbgroup.com | NRIC last4 + DDMMYYYY |
| AEON | estatement@aeonrewards.com.my | NRIC last 6 digits |

## Google Sheets Structure

**Sheet: `latest`** — one row per card (appendOrUpdate by `card_last4`)  
**Sheet: `history`** — append-only log of all statements  
**Sheet: `transactions`** — append-only log of all individual transactions

Columns for `latest`/`history`: `statement_date`, `payment_due_date`, `bank`, `card_last4`, `network`, `amount_due_myr`, `statement_amount_balance`, `cashback_amount`, `credit_limit`

## Setup

### Prerequisites
- Docker & Docker Compose
- Google Sheets OAuth2 credential configured in n8n
- Gmail OAuth2 credential configured in n8n
- Telegram Bot token configured in n8n
- Gemini API key

### 1. Clone the repo
```bash
git clone <your-repo-url>
cd credit-card-automation
```

### 2. Configure secrets
```bash
cp secrets.env.example secrets.env
# Edit secrets.env with your actual values
```

### 3. Start n8n
```bash
docker-compose up -d
```
The n8n UI will be available at `http://localhost:5678`

### 4. Set environment variables in n8n
Go to **n8n > Settings > Environment Variables** and add:
- `GEMINI_API_KEY` — your Google AI Studio API key

### 5. Update the password map in the workflow
In the `with password` node, replace the `<PLACEHOLDER>` values with your actual passwords based on your personal identifiers. See `secrets.env.example` for the format each bank uses.

### 6. Import the workflows
In n8n: **Workflows > Import from file** → import each file:

| File | Purpose |
|------|---------|
| `workflows/credit_card_statement_parser.json` | Main pipeline (Gmail → AI → Sheets → Telegram) |
| `workflows/credit_card_payment_due_reminder.json` | Daily payment due alerts |
| `workflows/credit_card_statement_missing_alert.json` | Missing statement alerts |
| `workflows/credit_card_summary.json` | Telegram command bot (optional, disabled by default) |

### 7. Update credentials & IDs
After import, re-link:
- Gmail OAuth2 credential
- Google Sheets OAuth2 credential  
- Telegram API credential
- Google Sheets document ID (your spreadsheet)
- Telegram chat ID

## Files

```
├── workflows/
│   ├── credit_card_statement_parser.json        # Main pipeline (sanitized)
│   ├── credit_card_payment_due_reminder.json    # Payment due reminders
│   ├── credit_card_statement_missing_alert.json # Missing statement alerts
│   └── credit_card_summary.json                 # Telegram command bot (disabled)
├── Dockerfile                                    # n8n image with qpdf
├── docker-compose.yml                            # Docker service configuration
├── secrets.env.example                           # Template — copy to secrets.env
└── .gitignore
```

## Security Notes

- `secrets.env` is gitignored — never commit it
- The workflow JSON files in this repo have all passwords and API keys replaced with placeholders
- Passwords are derived from personal identifiers (NRIC/DOB) — keep them private
