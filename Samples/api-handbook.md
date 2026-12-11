# Store API Reference

The complete reference: sections, methods and examples. The document is long on purpose, to test a long table of contents.

## 1. Getting started

Overview of “Getting started”: what is here and where to start.

### 1.1 Installation

Description: **installation**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/1/1" -H "Authorization: Bearer $TOKEN"
```

### 1.2 Access keys

Description: **access keys**. The method returns an object and code `200` on success.

### 1.3 First request

Description: **first request**. The method returns an object and code `200` on success.

### 1.4 Sandbox

Description: **sandbox**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/1/4" -H "Authorization: Bearer $TOKEN"
```

### 1.5 Limits

Description: **limits**. The method returns an object and code `200` on success.

### 1.6 API versions

Description: **api versions**. The method returns an object and code `200` on success.

## 2. Authentication

Overview of “Authentication”: what is here and where to start.

### 2.1 OAuth 2.0

Description: **oauth 2.0**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/2/1" -H "Authorization: Bearer $TOKEN"
```

### 2.2 Service tokens

Description: **service tokens**. The method returns an object and code `200` on success.

### 2.3 Refreshing a token

Description: **refreshing a token**. The method returns an object and code `200` on success.

### 2.4 Revoking access

Description: **revoking access**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/2/4" -H "Authorization: Bearer $TOKEN"
```

### 2.5 Scopes

Description: **scopes**. The method returns an object and code `200` on success.

### 2.6 Sign-in errors

Description: **sign-in errors**. The method returns an object and code `200` on success.

## 3. Orders

Overview of “Orders”: what is here and where to start.

### 3.1 Creating an order

Description: **creating an order**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/3/1" -H "Authorization: Bearer $TOKEN"
```

### 3.2 Statuses

Description: **statuses**. The method returns an object and code `200` on success.

### 3.3 Cancellation

Description: **cancellation**. The method returns an object and code `200` on success.

### 3.4 Returns

Description: **returns**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/3/4" -H "Authorization: Bearer $TOKEN"
```

### 3.5 Partial shipment

Description: **partial shipment**. The method returns an object and code `200` on success.

### 3.6 Change history

Description: **change history**. The method returns an object and code `200` on success.

### 3.7 Export

Description: **export**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/3/7" -H "Authorization: Bearer $TOKEN"
```

## 4. Customers

Overview of “Customers”: what is here and where to start.

### 4.1 Profile

Description: **profile**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/4/1" -H "Authorization: Bearer $TOKEN"
```

### 4.2 Addresses

Description: **addresses**. The method returns an object and code `200` on success.

### 4.3 Consents

Description: **consents**. The method returns an object and code `200` on success.

### 4.4 Merging duplicates

Description: **merging duplicates**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/4/4" -H "Authorization: Bearer $TOKEN"
```

### 4.5 Deleting data

Description: **deleting data**. The method returns an object and code `200` on success.

## 5. Catalog

Overview of “Catalog”: what is here and where to start.

### 5.1 Products

Description: **products**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/5/1" -H "Authorization: Bearer $TOKEN"
```

### 5.2 Variants

Description: **variants**. The method returns an object and code `200` on success.

### 5.3 Prices

Description: **prices**. The method returns an object and code `200` on success.

### 5.4 Stock

Description: **stock**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/5/4" -H "Authorization: Bearer $TOKEN"
```

### 5.5 Categories

Description: **categories**. The method returns an object and code `200` on success.

### 5.6 CSV import

Description: **csv import**. The method returns an object and code `200` on success.

### 5.7 Media files

Description: **media files**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/5/7" -H "Authorization: Bearer $TOKEN"
```

## 6. Payments

Overview of “Payments”: what is here and where to start.

### 6.1 Payment methods

Description: **payment methods**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/6/1" -H "Authorization: Bearer $TOKEN"
```

### 6.2 Two-step payment

Description: **two-step payment**. The method returns an object and code `200` on success.

### 6.3 Receipts

Description: **receipts**. The method returns an object and code `200` on success.

### 6.4 Refunds

Description: **refunds**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/6/4" -H "Authorization: Bearer $TOKEN"
```

### 6.5 Currencies

Description: **currencies**. The method returns an object and code `200` on success.

### 6.6 Fees

Description: **fees**. The method returns an object and code `200` on success.

## 7. Delivery

Overview of “Delivery”: what is here and where to start.

### 7.1 Rates

Description: **rates**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/7/1" -H "Authorization: Bearer $TOKEN"
```

### 7.2 Pickup points

Description: **pickup points**. The method returns an object and code `200` on success.

### 7.3 Tracking

Description: **tracking**. The method returns an object and code `200` on success.

### 7.4 International delivery

Description: **international delivery**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/7/4" -H "Authorization: Bearer $TOKEN"
```

### 7.5 Packaging

Description: **packaging**. The method returns an object and code `200` on success.

## 8. Webhooks

Overview of “Webhooks”: what is here and where to start.

### 8.1 Subscribing

Description: **subscribing**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/8/1" -H "Authorization: Bearer $TOKEN"
```

### 8.2 Request signature

Description: **request signature**. The method returns an object and code `200` on success.

### 8.3 Retries

Description: **retries**. The method returns an object and code `200` on success.

### 8.4 Event order

Description: **event order**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/8/4" -H "Authorization: Bearer $TOKEN"
```

### 8.5 Debugging

Description: **debugging**. The method returns an object and code `200` on success.

## 9. Search

Overview of “Search”: what is here and where to start.

### 9.1 Full-text search

Description: **full-text search**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/9/1" -H "Authorization: Bearer $TOKEN"
```

### 9.2 Filters

Description: **filters**. The method returns an object and code `200` on success.

### 9.3 Sorting

Description: **sorting**. The method returns an object and code `200` on success.

### 9.4 Pagination

Description: **pagination**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/9/4" -H "Authorization: Bearer $TOKEN"
```

### 9.5 Suggestions

Description: **suggestions**. The method returns an object and code `200` on success.

## 10. Reports

Overview of “Reports”: what is here and where to start.

### 10.1 Sales

Description: **sales**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/10/1" -H "Authorization: Bearer $TOKEN"
```

### 10.2 Stock

Description: **stock**. The method returns an object and code `200` on success.

### 10.3 Scheduled exports

Description: **scheduled exports**. The method returns an object and code `200` on success.

### 10.4 File formats

Description: **file formats**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/10/4" -H "Authorization: Bearer $TOKEN"
```

## 11. Errors

Overview of “Errors”: what is here and where to start.

### 11.1 Response codes

Description: **response codes**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/11/1" -H "Authorization: Bearer $TOKEN"
```

### 11.2 Error format

Description: **error format**. The method returns an object and code `200` on success.

### 11.3 Retrying requests

Description: **retrying requests**. The method returns an object and code `200` on success.

### 11.4 Idempotency

Description: **idempotency**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/11/4" -H "Authorization: Bearer $TOKEN"
```

## 12. Changes

Overview of “Changes”: what is here and where to start.

### 12.1 Version 3.4

Description: **version 3.4**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/12/1" -H "Authorization: Bearer $TOKEN"
```

### 12.2 Version 3.3

Description: **version 3.3**. The method returns an object and code `200` on success.

### 12.3 Version 3.2

Description: **version 3.2**. The method returns an object and code `200` on success.

### 12.4 Deprecated methods

Description: **deprecated methods**. The method returns an object and code `200` on success.

```bash
curl -s "https://api.example.com/v3/12/4" -H "Authorization: Bearer $TOKEN"
```
