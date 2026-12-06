# Public pilot offer

**Approved**: 2026-12-05 - user: "aprovo o plano"

## Problem

Prospects need a shareable explanation of the monthly delivery and a concrete offer before committing a closing date.

## Shape

1. A coordinator follows the prospecting link to the public offer.
2. They inspect the synthetic example and its existing video and archive.
3. A direct WhatsApp link starts an editable enquiry. The coordinator tracks pilot participation privately.

```mermaid
sequenceDiagram
    Coordinator->>Page: 1. Open offer
    Page-->>Coordinator: 2. Inspect synthetic delivery
    Coordinator->>WhatsApp: 3. Start conversation
```

Data: none - the page reads only public synthetic assets.

**Changes underneath**

Public presentation only. No operational data, session, or stored lead is required.

## Surface

| Route | In | Out | Status | Who |
| --- | --- | --- | --- | --- |
| GET /piloto.html | none | offer | 200 | public |

## Landing

None - static presentation and reusable demonstration assets.

## Criteria

### S1: Review and discuss the pilot (P1)

**Acceptance Criteria**

1. WHEN a visitor opens the offer THEN the page SHALL show the three-organization assisted close, optional R$ 99 monthly continuation per organization, and direct WhatsApp contact.
2. WHEN a visitor inspects the example THEN the page SHALL explain the R$ 480 payment, its R$ 300 and R$ 180 notes, its summary row, and provide the synthetic archive and 90-second video without registration.
3. WHEN a coordinator evaluates the offer THEN the page SHALL explain roles, missing documents, bank compatibility, a 15-minute conversation and the four common questions.
4. WHEN the operator uses the prospecting guide THEN it SHALL connect the page to five interviews, three trials and paid use by two organizations in the second month.

## Out of scope

Paid media, deployment and automated outreach.

## Assumptions

Existing pilot assets contain synthetic data. The supplied WhatsApp number is the public offer destination.

**Open questions:** none.

## Sources

Existing pilot kit and approved conversation plan. Comparable sites informed copy and sequence only.
