# Online orders: connector setup (UrbanPiper)

Katha Pustakam 4.0.0 can take Zomato, Swiggy and other app orders in two
ways:

1. **By hand (always available).** Orders → *New online order*, pick the
   app, type its order number, add the dishes. No account or setup is
   needed beyond the app rates in Settings → Restaurant.
2. **Automatically, through UrbanPiper** (optional). UrbanPiper relays
   orders from Zomato, Swiggy and others to one API. This page covers that
   option.

The connector is off until every field below is filled in. Until then
nothing is sent anywhere.

## Before you start

- An UrbanPiper account with the shop's store (location) set up, and the
  shop's Zomato and Swiggy listings linked to it.
- The menu in UrbanPiper uses the same item codes as the app. Use each
  dish's **short code**: Settings → Restaurant → the app's menu → *Save menu
  file* writes them in the *Item code* column.
- An API username and API key from UrbanPiper.

## How orders reach the PC

UrbanPiper sends each new order to a web address (a webhook). The shop PC
sits behind the shop's router and cannot receive one. The connector instead
reads new orders from a **feed URL**:

- the feed returns the webhook payloads received since the last read, as a
  JSON list (or `{"orders": [...]}`);
- it is read every 20 seconds, with the header
  `Authorization: apikey <username>:<key>`;
- the app ignores orders it already has, so the feed may return an order
  more than once.

The feed can be a small relay service that receives UrbanPiper's webhook and
keeps the payloads, or a polling endpoint, if UrbanPiper provides one for
the account. Ask UrbanPiper which they recommend.

## Settings

Settings → Restaurant → *Receive orders automatically*:

| Field | What to enter |
|-------|---------------|
| Connector | UrbanPiper |
| New orders address (feed URL) | The feed described above |
| API username, API key | From UrbanPiper |
| Store (location) id | The store's reference id in UrbanPiper |
| Usual preparation time | Minutes, sent with *Accept* |

These settings are kept on the PC only. They are not synced to phones, but
they are inside backups.

## What the app sends

| Action | Call |
|--------|------|
| Accept | `PUT /external/api/v1/orders/<id>/status/` with `new_status: Acknowledged` |
| Reject | the same, with `Cancelled` and the reason chosen |
| Food ready (tell app) | the same, with `Food Ready` |

## What the app reads from an order

`order.details.id` (UrbanPiper's id), `order.details.ext_platforms[0]` (app
name and its order number), `order.details.order_total`,
`order.details.instructions`, `order.details.created`, `order.items[]`
(`merchant_id`, `title`, `quantity`, `price`, `instructions`) and
`customer.name`.

## Check before going live

The connector was built from UrbanPiper's published payload formats, without
a live account. Before relying on it:

1. Compare the field names above, and the status values, with the API
   documentation of your account.
2. Place a test order and check that it appears on Orders with the right
   dishes, prices and order number.
3. Accept it, and check that the app shows it as accepted.
4. Mark it ready, bill it, and later check the payout in Payments → Online
   payouts.

If something does not match, the connector code is in
`lib/features/channels/connectors/urbanpiper_connector.dart`. Its tests in
`test/channels_test.dart` hold a sample payload to update.
