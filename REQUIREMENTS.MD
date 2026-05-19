# Amazon Connect Contact Flow Specification — SEEN-Inbound

---

# 1. Overview

Create a new Amazon Connect inbound contact flow named:

**SEEN-Inbound**

This flow must support:
- Voice (DTMF-based only)
- Chat (menu-driven interactions)

---

# 2. Global Design Requirements

## Channels
- Voice: DTMF only (no speech recognition)
- Chat: structured menu selection

## Observability
- Contact flow logging enabled
- Call recording enabled (voice)
- CloudWatch logging for all Lambdas and flow steps

## Data Stores
- SEEN validation DynamoDB table
- Substation validation DynamoDB table
- Check-in / Check-out DynamoDB Global Table (ACGR-wide)

## Status Model
- `CHECKED_IN`
- `CHECKED_OUT`

Records are never deleted.

---

# 3. Main Menu

## Welcome Prompt

Present options:

1. Check-In  
2. Check-Out  
3. Transfer Call (Voice Only)

## Input Handling
- DTMF input for voice
- Menu selection for chat
- No-input / no-match retries:
  - 1 initial attempt + 2 retries
- Graceful disconnect after retries exhausted

---

# 4. Option 1 — Check-In Flow

## Step 1 — SEEN ID Entry

- Prompt: Enter 8-digit SEEN ID
- Validation:
  - Numeric only
  - Exactly 8 digits
  - 3 attempts allowed

### Lambda Validation
- Validate SEEN ID in DynamoDB

If invalid:
- Retry once
- If still invalid → graceful exit

If valid → continue

---

## Step 2 — Substation ID Entry

- Prompt for Substation ID
- Validate via DynamoDB

If invalid:
- 1 retry allowed
- Else exit

If valid → continue

---

## Step 3 — Phone Number Entry

- Capture numeric phone number
- Validate input format
- Handle no-input / no-match retries

---

## Step 4 — Persist Check-In Record

Invoke Lambda to write to DynamoDB Global Table:

### Stored Fields
- SEEN ID
- Substation ID
- Phone number
- Check-in timestamp
- Contact ID
- Channel (voice/chat)
- Connect instance ID
- Flow name
- Status = `CHECKED_IN`

---

# 5. Option 2 — Check-Out Flow

## Step 1 — SEEN ID Entry

- 8-digit numeric input
- 3 attempts allowed

---

## Step 2 — Substation ID Entry

- Validate against Substation DynamoDB table
- 1 retry allowed if invalid

---

## Step 3 — Validate Active Check-In

Lambda must verify:
- SEEN ID exists
- Substation ID matches
- Active record exists
- Status = `CHECKED_IN`

If no match:
- Retry full entry once
- Then exit gracefully

---

## Step 4 — Update Record (NO DELETE)

Update DynamoDB record:

### Update Fields
- Status = `CHECKED_OUT`
- Checkout timestamp
- Checkout contact ID
- Checkout channel
- Checkout Connect instance ID
- Checkout flow name

### Preserve Fields
- Check-in timestamp
- SEEN ID
- Substation ID
- Phone number

---

## Step 5 — Confirmation

“Your check-out has been completed successfully.”

Disconnect gracefully.

---

# 6. Option 3 — Call Transfer Flow (VOICE ONLY)

> ⚠️ This option is NOT available in Chat channel.

## Menu Prompt (Voice Only)

Present options:

1. Transfer Option 1  
2. Transfer Option 2  
3. Transfer Option 3  

---

## Chat Behavior

If user is on Chat channel:
- Do NOT show Option 3
- Option 3 must be hidden or disabled
- Only Options 1 and 2 are available (if transfer is required via chat, it must be handled separately outside this flow)

---

## Input Handling (Voice Only)

- DTMF input required
- 3 attempts allowed
- No-input / no-match retry handling

---

## Transfer Execution

On valid selection:
- Immediately transfer call to configured destination

### Destinations (Configurable)
- Destination 1
- Destination 2
- Destination 3

Destinations must be configurable (not hardcoded in prompts).

---

## Logging

Log:
- Selected option
- Destination
- Contact ID
- Channel type
- Timestamp
- Success/failure

---

## Failure Handling
- Transfer failure message
- Retry option (if applicable)
- Graceful disconnect after retries exhausted

---

# 7. Lambda Requirements

All Lambdas must:
- Be modular
- Return structured JSON
- Handle errors gracefully
- Log to CloudWatch
- Support voice + chat flows

---

# 8. DynamoDB Requirements

## Tables
- SEEN validation table
- Substation validation table
- Global check-in/check-out table

## Global Table Requirements
- Multi-region ACGR support
- Audit-ready check-in/out lifecycle tracking

---

# 9. Contact Attributes

Must persist across flow:

- SEEN ID
- Substation ID
- Phone number
- Status
- Contact ID
- Channel type

---

# 10. Error Handling Standards

Across all flows:
- No input → retry
- Invalid input → retry
- Lambda failure → fallback message
- DynamoDB failure → fallback message
- Retry exhaustion → graceful disconnect

All errors must be logged in CloudWatch.

---

# 11. Expandability

Design must support:
- New menu options
- Additional validation steps
- More transfer destinations
- Future workflow expansion without redesign