# EmberMark

Product-level carbon footprint verification on the Stacks blockchain. EmberMark provides an immutable, auditable registry of product emissions data so that greenwashing has nowhere to hide. Manufacturers register products, accredited verifiers submit lifecycle emissions records, and anyone in the world can audit the full chain of custody on-chain.

---

## Table of Contents

- [Overview](#overview)
- [Architecture](#architecture)
- [Roles](#roles)
- [Features](#features)
- [Data Structures](#data-structures)
- [Error Reference](#error-reference)
- [Contract Functions](#contract-functions)
  - [Admin Management](#admin-management)
  - [Verifier Management](#verifier-management)
  - [Product Registration](#product-registration)
  - [Emissions Record Submission](#emissions-record-submission)
  - [Record Verification Workflow](#record-verification-workflow)
  - [Read-Only Queries](#read-only-queries)
- [Emissions Encoding](#emissions-encoding)
- [GHG Protocol Scope Codes](#ghg-protocol-scope-codes)
- [Record Status Codes](#record-status-codes)
- [Installation](#installation)
- [Running Tests](#running-tests)
- [Deployment](#deployment)
- [Auditing a Product On-Chain](#auditing-a-product-on-chain)
- [Security Considerations](#security-considerations)
- [License](#license)

---

## Overview

EmberMark is a Clarity smart contract deployed on the Stacks blockchain. It solves a fundamental trust problem in sustainability reporting: emissions claims made by manufacturers are self-reported and unverifiable by consumers or regulators. EmberMark replaces that trust gap with cryptographic proof. Every emissions figure is submitted by an independently accredited verifier, confirmed by a second independent verifier, and permanently recorded on-chain alongside a SHA-256 hash of the supporting evidence document.

The result is a public, tamper-proof carbon label for any registered product that any party can inspect at any time.

---

## Architecture

```
contract-owner
    |
    |-- manages --> admins
    |                  |
    |                  |-- registers --> verifiers
    |                  |-- registers --> products (on behalf of manufacturers)
    |
    |-- verifiers --> submit emissions records
    |                  |
    |                  |-- second verifier confirms --> STATUS-VERIFIED
    |                  |-- verifier or admin disputes --> STATUS-DISPUTED
    |                  |-- admin resolves --> STATUS-VERIFIED
    |                  |-- submitter or admin retracts --> STATUS-RETRACTED
    |
    |-- public --> read-only access to all data
```

---

## Roles

| Role | Description |
|---|---|
| contract-owner | The principal that deployed the contract. Manages admins and verifiers. Cannot be changed after deployment. |
| admin | Trusted operator. Can register and deactivate verifiers, register products on behalf of manufacturers, and resolve disputes. Includes the contract-owner. |
| verifier | Accredited third-party organisation. Submits emissions records and confirms records submitted by other verifiers. Cannot self-verify. |
| manufacturer | Any principal. Can self-register products and retire their own products. |
| public | Anyone. Full read-only access to all registry data. |

---

## Features

- Immutable emissions records: core record fields are written once and never overwritten.
- Two-verifier confirmation: a record cannot reach verified status unless a second independent accredited verifier confirms it.
- Self-verify prevention: the verifier who submits a record is blocked from also confirming it.
- GHG Protocol alignment: scope codes 1, 2, and 3 are enforced at the contract level.
- Evidence anchoring: a SHA-256 hash of the off-chain evidence document is stored on-chain, binding the record to its supporting documentation.
- Dispute and retraction workflow: disputed records are flagged with a reason; retractions are permanent but the reason is stored alongside the record.
- Public carbon label: a single read-only call returns the summarised, latest verified carbon label for any product.
- Manufacturer enumeration: per-manufacturer product counts are maintained for off-chain indexing.
- No upgradability: there is no proxy or migration path. Immutability is the guarantee.

---

## Data Structures

### admins

| Field | Type | Description |
|---|---|---|
| admin | principal | Map key. The admin's principal. |
| added-at | uint | Block height at which the admin was added. |
| added-by | principal | Principal who added this admin (always the contract-owner). |

### verifiers

| Field | Type | Description |
|---|---|---|
| verifier | principal | Map key. The verifier's principal. |
| name | string-ascii 64 | Organisation name. |
| accreditation | string-ascii 64 | Accreditation standard, e.g. "ISO 14064" or "Gold Standard". |
| active | bool | Whether the verifier is currently authorised to submit and confirm records. |
| added-at | uint | Block height at which the verifier was registered. |
| added-by | principal | Admin who registered the verifier. |
| record-count | uint | Running total of records this verifier has submitted. |

### products

| Field | Type | Description |
|---|---|---|
| product-id | uint | Map key. Auto-incrementing identifier. |
| name | string-ascii 128 | Product display name. |
| sku | string-ascii 64 | Stock-keeping unit or internal product code. |
| category | string-ascii 64 | Product category, e.g. "Apparel", "Electronics". |
| manufacturer | principal | Principal that owns this product entry. |
| registered-by | principal | Admin or manufacturer who created the entry. |
| registered-at | uint | Block height at registration. |
| retired | bool | Whether the product has been retired from active use. |
| retired-at | uint | Block height at retirement, or 0 if not retired. |
| record-count | uint | Total number of emissions records submitted for this product. |
| latest-record | uint | Record ID of the most recent verified record, or 0 if none. |

### emissions-records

| Field | Type | Description |
|---|---|---|
| record-id | uint | Map key. Auto-incrementing identifier. |
| product-id | uint | The product this record belongs to. |
| scope | uint | GHG Protocol scope: 1, 2, or 3. |
| co2e-kg | uint | kg CO2-equivalent with 3 implied decimal places (see Emissions Encoding). |
| unit-description | string-ascii 64 | Functional unit, e.g. "per unit", "per kg", "per litre". |
| methodology | string-ascii 128 | Assessment methodology, e.g. "ISO 14040 LCA". |
| evidence-hash | buff 32 | SHA-256 hash of the off-chain evidence document. |
| submitted-by | principal | Verifier who submitted this record. |
| submitted-at | uint | Block height at submission. |
| status | uint | Current status code (0 Pending, 1 Verified, 2 Disputed, 3 Retracted). |
| verified-by | optional principal | Second verifier who confirmed the record, or none. |
| verified-at | uint | Block height of confirmation, or 0. |
| dispute-reason | string-ascii 256 | Reason for dispute if status is Disputed, otherwise empty. |
| retract-reason | string-ascii 256 | Reason for retraction if status is Retracted, otherwise empty. |

---

## Error Reference

| Code | Constant | Meaning |
|---|---|---|
| u100 | ERR-NOT-OWNER | Caller is not the contract-owner. |
| u101 | ERR-NOT-ADMIN | Caller is not an admin or the contract-owner. |
| u102 | ERR-NOT-VERIFIER | Caller is not an active verifier. |
| u103 | ERR-NOT-AUTHORIZED | Caller lacks permission for this operation. |
| u104 | ERR-PRODUCT-NOT-FOUND | No product exists with the given product-id. |
| u105 | ERR-PRODUCT-EXISTS | A product with this identifier already exists. |
| u106 | ERR-RECORD-NOT-FOUND | No emissions record exists with the given record-id. |
| u107 | ERR-VERIFIER-NOT-FOUND | No verifier exists with the given principal. |
| u108 | ERR-VERIFIER-EXISTS | A verifier with this principal is already registered. |
| u109 | ERR-ADMIN-EXISTS | This principal is already an admin. |
| u110 | ERR-ADMIN-NOT-FOUND | No admin exists with this principal. |
| u111 | ERR-PRODUCT-RETIRED | The product has been retired; no further records may be submitted. |
| u112 | ERR-INVALID-SCOPE | Scope must be 1, 2, or 3. |
| u113 | ERR-INVALID-UNIT | unit-description must not be empty. |
| u114 | ERR-ZERO-EMISSIONS | co2e-kg must be greater than zero. |
| u115 | ERR-EMPTY-STRING | A required string field was empty. |
| u116 | ERR-RECORD-DISPUTED | The record is already in disputed status. |
| u117 | ERR-ALREADY-VERIFIED | The record is already verified. |
| u118 | ERR-RECORD-NOT-PENDING | The record is not in the expected status for this operation. |
| u119 | ERR-SELF-VERIFY | A verifier cannot confirm their own submission. |

---

## Contract Functions

### Admin Management

#### add-admin

```
(add-admin (new-admin principal)) -> (response bool uint)
```

Grants admin privileges to `new-admin`. Only the contract-owner may call this function. Fails with `ERR-ADMIN-EXISTS` if the principal is already an admin.

| Parameter | Type | Description |
|---|---|---|
| new-admin | principal | The principal to promote to admin. |

---

#### remove-admin

```
(remove-admin (old-admin principal)) -> (response bool uint)
```

Revokes admin privileges from `old-admin`. Only the contract-owner may call this function. Fails with `ERR-ADMIN-NOT-FOUND` if the principal is not an admin.

| Parameter | Type | Description |
|---|---|---|
| old-admin | principal | The admin principal to remove. |

---

### Verifier Management

#### register-verifier

```
(register-verifier
  (verifier-principal principal)
  (name              (string-ascii 64))
  (accreditation     (string-ascii 64))
) -> (response bool uint)
```

Registers a new accredited verifier. Callable by any admin. Both `name` and `accreditation` must be non-empty strings. The verifier is set to active on registration.

| Parameter | Type | Description |
|---|---|---|
| verifier-principal | principal | The principal of the verifier organisation. |
| name | string-ascii 64 | Human-readable organisation name. |
| accreditation | string-ascii 64 | Accreditation standard or body, e.g. "ISO 14064". |

---

#### deactivate-verifier

```
(deactivate-verifier (verifier-principal principal)) -> (response bool uint)
```

Sets a verifier's `active` flag to false, preventing them from submitting or confirming any further records. Callable by any admin. Fails with `ERR-VERIFIER-NOT-FOUND` if the principal is not a registered verifier.

| Parameter | Type | Description |
|---|---|---|
| verifier-principal | principal | The verifier to deactivate. |

---

#### reactivate-verifier

```
(reactivate-verifier (verifier-principal principal)) -> (response bool uint)
```

Restores a previously deactivated verifier to active status. Callable by any admin.

| Parameter | Type | Description |
|---|---|---|
| verifier-principal | principal | The verifier to reactivate. |

---

### Product Registration

#### register-product

```
(register-product
  (name         (string-ascii 128))
  (sku          (string-ascii 64))
  (category     (string-ascii 64))
  (manufacturer principal)
) -> (response uint uint)
```

Registers a new product on behalf of a manufacturer. Callable by admins only. Returns the auto-assigned `product-id` on success. Both `name` and `sku` must be non-empty.

| Parameter | Type | Description |
|---|---|---|
| name | string-ascii 128 | Product display name. |
| sku | string-ascii 64 | Stock-keeping unit or product code. |
| category | string-ascii 64 | Product category. May be empty. |
| manufacturer | principal | The principal that owns and is accountable for this product. |

---

#### self-register-product

```
(self-register-product
  (name     (string-ascii 128))
  (sku      (string-ascii 64))
  (category (string-ascii 64))
) -> (response uint uint)
```

Allows any principal to register their own product directly, without requiring admin involvement. The caller becomes the manufacturer. Returns the auto-assigned `product-id` on success.

| Parameter | Type | Description |
|---|---|---|
| name | string-ascii 128 | Product display name. |
| sku | string-ascii 64 | Stock-keeping unit or product code. |
| category | string-ascii 64 | Product category. May be empty. |

---

#### retire-product

```
(retire-product (product-id uint)) -> (response bool uint)
```

Marks a product as retired. Retired products cannot receive new emissions records. Callable by the owning manufacturer or any admin. Fails with `ERR-PRODUCT-RETIRED` if already retired.

| Parameter | Type | Description |
|---|---|---|
| product-id | uint | The ID of the product to retire. |

---

### Emissions Record Submission

#### submit-emissions-record

```
(submit-emissions-record
  (product-id       uint)
  (scope            uint)
  (co2e-kg          uint)
  (unit-description (string-ascii 64))
  (methodology      (string-ascii 128))
  (evidence-hash    (buff 32))
) -> (response uint uint)
```

Submits a new emissions record for a registered, non-retired product. Callable by active verifiers only. The record is created with status Pending. Returns the auto-assigned `record-id` on success.

`co2e-kg` is stored with 3 implied decimal places. Provide `u12345` to represent 12.345 kg CO2e. See [Emissions Encoding](#emissions-encoding) for details.

`evidence-hash` must be the SHA-256 hash of the off-chain evidence document that supports this submission.

| Parameter | Type | Description |
|---|---|---|
| product-id | uint | ID of the product this record belongs to. |
| scope | uint | GHG Protocol scope: 1, 2, or 3. |
| co2e-kg | uint | kg CO2-equivalent, scaled by 1000 (3 implied decimal places). Must be greater than zero. |
| unit-description | string-ascii 64 | Functional unit, e.g. "per unit", "per kg". Must be non-empty. |
| methodology | string-ascii 128 | Assessment methodology. Must be non-empty. |
| evidence-hash | buff 32 | SHA-256 digest of the supporting evidence document. |

---

### Record Verification Workflow

#### verify-record

```
(verify-record (record-id uint)) -> (response bool uint)
```

A second active verifier independently confirms that an emissions record is accurate. The verifier who originally submitted the record cannot call this function on their own submission (`ERR-SELF-VERIFY`). The record must be in Pending status. On success the record transitions to Verified and the product's `latest-record` pointer is updated.

| Parameter | Type | Description |
|---|---|---|
| record-id | uint | ID of the pending record to verify. |

---

#### dispute-record

```
(dispute-record (record-id uint) (reason (string-ascii 256))) -> (response bool uint)
```

Flags a Pending or Verified record as Disputed. Callable by any active verifier or admin. A non-empty reason must be provided and is stored immutably on the record.

| Parameter | Type | Description |
|---|---|---|
| record-id | uint | ID of the record to dispute. |
| reason | string-ascii 256 | Explanation of why the record is being disputed. Must be non-empty. |

---

#### resolve-dispute

```
(resolve-dispute (record-id uint)) -> (response bool uint)
```

Resolves a Disputed record back to Verified status following independent investigation. Callable by admins only. The dispute-reason field is cleared. The product's `latest-record` pointer is updated.

| Parameter | Type | Description |
|---|---|---|
| record-id | uint | ID of the disputed record to resolve. |

---

#### retract-record

```
(retract-record (record-id uint) (reason (string-ascii 256))) -> (response bool uint)
```

Permanently retracts a record. The status is set to Retracted and the retraction reason is stored immutably alongside the record. Callable by the original submitting verifier or any admin. A record cannot be retracted twice.

| Parameter | Type | Description |
|---|---|---|
| record-id | uint | ID of the record to retract. |
| reason | string-ascii 256 | Explanation for the retraction. Must be non-empty. |

---

### Read-Only Queries

#### get-product

```
(get-product (product-id uint)) -> (optional { ... })
```

Returns the full product entry for the given `product-id`, or `none` if not found.

---

#### get-emissions-record

```
(get-emissions-record (record-id uint)) -> (optional { ... })
```

Returns the full emissions record for the given `record-id`, or `none` if not found.

---

#### get-product-record-id

```
(get-product-record-id (product-id uint) (index uint)) -> (optional { record-id: uint })
```

Returns the `record-id` at position `index` in the ordered list of records for a product. Use this together with `get-product` (which exposes `record-count`) to paginate through all records for a product.

---

#### get-verifier-info

```
(get-verifier-info (verifier-principal principal)) -> (optional { ... })
```

Returns the full verifier entry for the given principal, or `none` if not registered.

---

#### get-admin-info

```
(get-admin-info (admin-principal principal)) -> (optional { added-at: uint, added-by: principal })
```

Returns metadata about the given admin principal, or `none` if not an admin. Does not return information about the contract-owner unless they have been explicitly added to the admins map.

---

#### get-manufacturer-product-count

```
(get-manufacturer-product-count (manufacturer principal)) -> uint
```

Returns the total number of products registered under the given manufacturer principal.

---

#### get-total-products

```
(get-total-products) -> uint
```

Returns the total number of products ever registered across all manufacturers. Because product IDs are auto-incrementing starting at 1, this value also equals the highest product ID assigned.

---

#### get-total-records

```
(get-total-records) -> uint
```

Returns the total number of emissions records ever submitted across all products.

---

#### get-latest-verified-record

```
(get-latest-verified-record (product-id uint)) -> (optional { ... })
```

Returns the full emissions record that is currently the most recent verified record for the given product, or `none` if no verified record exists.

---

#### get-carbon-label

```
(get-carbon-label (product-id uint))
  -> (optional {
       co2e-kg:          uint,
       scope:            uint,
       unit-description: (string-ascii 64),
       methodology:      (string-ascii 128),
       verified-by:      (optional principal),
       verified-at:      uint
     })
```

Returns a summarised, consumer-facing carbon label derived from the product's latest verified emissions record. Returns `none` if no verified record exists. This is the primary query for downstream applications such as product pages, QR code lookups, and sustainability dashboards.

---

#### check-verifier

```
(check-verifier (who principal)) -> bool
```

Returns `true` if the given principal is currently an active verifier, `false` otherwise.

---

#### check-admin

```
(check-admin (who principal)) -> bool
```

Returns `true` if the given principal is the contract-owner or a registered admin, `false` otherwise.

---

#### get-contract-owner

```
(get-contract-owner) -> principal
```

Returns the principal of the contract-owner. This value is fixed at deployment and never changes.

---

## Emissions Encoding

The `co2e-kg` field stores kilograms of CO2-equivalent as an unsigned integer with three implied decimal places. Multiply the stored integer by 0.001 to obtain the human-readable figure.

| Stored value | Human-readable |
|---|---|
| u1 | 0.001 kg CO2e |
| u100 | 0.100 kg CO2e |
| u1000 | 1.000 kg CO2e |
| u12345 | 12.345 kg CO2e |
| u1000000 | 1000.000 kg CO2e |

When submitting a record, multiply your figure by 1000 and round to the nearest integer. For example, 4.782 kg CO2e per unit is submitted as `u4782`.

---

## GHG Protocol Scope Codes

| Constant | Value | Meaning |
|---|---|---|
| SCOPE-1 | u1 | Direct emissions from sources owned or controlled by the manufacturer. |
| SCOPE-2 | u2 | Indirect emissions from the generation of purchased electricity, heat, or steam. |
| SCOPE-3 | u3 | All other indirect emissions in the value chain, including full lifecycle assessment. |

---

## Record Status Codes

| Constant | Value | Meaning |
|---|---|---|
| STATUS-PENDING | u0 | Submitted by a verifier; awaiting confirmation by a second verifier. |
| STATUS-VERIFIED | u1 | Confirmed by a second independent verifier. |
| STATUS-DISPUTED | u2 | Flagged as inaccurate by a verifier or admin. Under investigation. |
| STATUS-RETRACTED | u3 | Permanently withdrawn. Reason stored on-chain. |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) 2.x or later
- [Node.js](https://nodejs.org/) 18 or later (for test suite)
- [Git](https://git-scm.com/)

### Install Clarinet

**macOS (Homebrew)**

```sh
brew install clarinet
```

**Linux / WSL**

```sh
curl -L https://github.com/hirosystems/clarinet/releases/latest/download/clarinet-linux-x64.tar.gz | tar xz
sudo mv clarinet /usr/local/bin
```

**Windows**

Download the latest MSI installer from the [Clarinet releases page](https://github.com/hirosystems/clarinet/releases).

Verify installation:

```sh
clarinet --version
```

### Clone and Set Up the Project

```sh
git clone https://github.com/your-org/embermark.git
cd embermark
clarinet check
```

`clarinet check` parses and type-checks all Clarity contracts. A clean output with no errors confirms the setup is correct.

---

## Running Tests

Unit tests are written using Clarinet's Simnet testing environment with Vitest.

Install Node dependencies:

```sh
npm install
```

Run the full test suite:

```sh
clarinet test
```

Run a specific test file:

```sh
clarinet test tests/embermark.test.ts
```

Run tests with verbose output:

```sh
clarinet test --reporter verbose
```

---

## Deployment

### Deploy to Devnet (local)

Start a local Stacks devnet:

```sh
clarinet devnet start
```

In a separate terminal, deploy the contract:

```sh
clarinet deployments apply --devnet
```

### Deploy to Testnet

Configure your deployer wallet in `settings/Testnet.toml` and fund it with test STX from the [Stacks Testnet Faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

Generate a deployment plan:

```sh
clarinet deployments generate --testnet
```

Apply the deployment:

```sh
clarinet deployments apply --testnet
```

### Deploy to Mainnet

Configure your deployer wallet in `settings/Mainnet.toml`. Ensure the wallet holds sufficient STX to cover transaction fees.

Generate a mainnet deployment plan:

```sh
clarinet deployments generate --mainnet
```

Review the generated plan in `deployments/default.mainnet-plan.yaml` before proceeding.

Apply the deployment:

```sh
clarinet deployments apply --mainnet
```

After deployment, the contract address takes the form:

```
<deployer-principal>.embermark
```

Record this address. It is permanent and immutable.

### Post-Deployment Setup

After the contract is deployed, the contract-owner must complete the following steps before any emissions records can be submitted.

1. Add at least one admin (optional but recommended for operational separation):

```sh
# Using Clarinet console or a signed transaction
(contract-call? .embermark add-admin 'SP2...)
```

2. Register at least one accredited verifier:

```sh
(contract-call? .embermark register-verifier
  'SP3...
  "GreenCert International"
  "ISO 14064-3:2019"
)
```

3. Register products either via an admin calling `register-product` or via manufacturers calling `self-register-product` directly.

---

## Auditing a Product On-Chain

Anyone can audit a product's full emissions history using only read-only calls. No wallet or transaction is required.

**Step 1: Retrieve the product entry.**

```clarity
(contract-call? 'SP...embermark get-product u1)
```

Note the `record-count` field. This tells you how many emissions records exist for this product.

**Step 2: Retrieve the quick carbon label.**

```clarity
(contract-call? 'SP...embermark get-carbon-label u1)
```

This returns the summarised latest verified record, including the CO2e figure, scope, methodology, and the principal of the confirming verifier.

**Step 3: Enumerate all records.**

Use `get-product-record-id` with indices from 0 to `record-count - 1` to retrieve every record ID associated with the product, then call `get-emissions-record` for each.

```clarity
(contract-call? 'SP...embermark get-product-record-id u1 u0)
(contract-call? 'SP...embermark get-emissions-record u7)
```

**Step 4: Verify the evidence hash.**

Take the `evidence-hash` field from any record. Obtain the original evidence document from the verifier or their public repository. Compute its SHA-256 hash and confirm it matches. If the hashes match, the on-chain record is anchored to that exact document.

**Step 5: Confirm verifier accreditation.**

Use the `verified-by` principal from the record to look up the verifier's registration details.

```clarity
(contract-call? 'SP...embermark get-verifier-info 'SP3...)
```

The `accreditation` field shows the standard under which this verifier operates.

---

## Security Considerations

**Immutability of core fields.** The `emissions-records` map has no update path for core data fields (`co2e-kg`, `scope`, `evidence-hash`, `submitted-by`, `submitted-at`, `methodology`, `unit-description`). These are written exactly once. Status transitions append information; they do not overwrite data.

**Two-party verification.** A single verifier cannot move a record to Verified status without a second independent active verifier confirming it. The `ERR-SELF-VERIFY` guard is enforced at the contract level.

**Evidence hash binding.** The SHA-256 hash in `evidence-hash` cryptographically binds the on-chain record to a specific off-chain document. Substituting a different document is detectable by anyone who recomputes the hash.

**No owner escape hatch.** The contract-owner has no special powers over emissions records or product data beyond what is available to admins. There is no mechanism to delete a product or record, or to modify historical data.

**Retirement is one-way.** Once a product is retired, no further emissions records can be submitted. There is no mechanism to un-retire a product.

**Retraction preserves the record.** Retracting a record does not delete it. The record remains visible on-chain with status Retracted and the retraction reason stored immutably. This preserves the audit trail.

**No upgradability.** There is no proxy pattern, migration function, or owner-controlled upgrade path. The contract as deployed is the contract in perpetuity.

---

## License

This project is released under the MIT License. See `LICENSE` for the full text.