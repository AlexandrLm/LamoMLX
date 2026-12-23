# Tidepool API guide

## Overview

Tidepool stores readings from water sensors and serves them over HTTPS. Every request goes to `https://api.tidepool.example/v2`. Version 1 still answers but is read-only and will be switched off on 30 September 2026.

## Authentication

Send your key in the `X-Tidepool-Key` header. Keys are created in the dashboard and belong to a project, not to a person. A key that has not been used for 180 days is disabled automatically; an owner can enable it again within 30 days.

Never put a key in a query string: query strings are written to the access log.

## Rate limits

The free plan allows 60 requests per minute, the Reef plan 600 and the Ocean plan 6,000. When you exceed the limit, the API answers with status 429 and a `Retry-After` header in seconds. Bulk uploads count as one request regardless of size.

## Sending readings

`POST /readings` accepts up to 5,000 readings in one body. Each reading needs a sensor id, a UTC timestamp and a value. Readings older than 14 days are rejected with status 422, unless the project has the backfill flag.

Duplicates are ignored: two readings with the same sensor and timestamp are stored once, and the first value wins.

## Querying

`GET /readings` returns pages of 1,000 items. Follow the `next` cursor until it is null. A cursor expires after 15 minutes. Use the `resolution` parameter to get averages instead of raw values: `1m`, `15m`, `1h` or `1d`.

## Alerts

An alert watches one sensor and fires when the value stays beyond a threshold for a chosen time. Alerts are delivered by e-mail or webhook. A webhook has to answer within 5 seconds; otherwise we retry four times over the next hour and then mark the delivery as failed. A single project can hold 200 alerts.

## Data retention

Raw readings are kept for 13 months on the Reef plan and for 5 years on the Ocean plan. On the free plan they are deleted after 30 days. Daily averages are kept forever on every plan.

## Errors

| Status | Meaning | What to do |
| --- | --- | --- |
| 401 | The key is missing or disabled | Check the header, enable the key |
| 409 | The sensor id belongs to another project | Register the sensor again |
| 422 | The reading is malformed or too old | Fix the body, do not retry |
| 429 | Too many requests | Wait for `Retry-After` seconds |
| 503 | Maintenance | Retry with exponential backoff |

## Regions

Data is stored in Frankfurt by default. Ocean customers can choose Montreal or Osaka when the project is created. The region cannot be changed later.
