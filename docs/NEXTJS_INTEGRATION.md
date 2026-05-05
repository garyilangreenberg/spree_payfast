# PayFast on a Next.js storefront

The Spree 4.x flow (Rails-rendered auto-submit form) doesn't work in a Next.js storefront. This gem now exposes a Store API endpoint that returns the form data; your storefront submits it client-side.

## Flow

```
Customer at /checkout/[id] picks PayFast
  └─> storefront POSTs /api/v3/store/carts/:cart_id/payments
      └─> Spree creates a Spree::Payment row (state=checkout)
  └─> storefront GETs /api/v3/store/carts/:cart_id/payfast/checkout
      └─> returns { process_url, fields }
  └─> storefront renders <form action={process_url} method="POST"/> with hidden inputs
  └─> form auto-submits → browser POSTs to PayFast
Customer pays on PayFast
  ├─> redirect back to return_url (storefront /order-placed/:cart_id)
  └─> server-to-server: PayFast posts ITN to https://YOUR_RAILS_HOST/payfast/itn
        └─> Spree marks the payment complete, advances order state
```

The ITN webhook is the source of truth; the storefront return URL is purely cosmetic.

## 1. API request

```ts
// apps/storefront/src/lib/data/payfast.ts
import "server-only";

export async function getPayfastCheckoutData(opts: {
  cartId: string;
  cartToken: string;
  paymentMethodId: number;
  returnUrl: string;
  cancelUrl: string;
}) {
  const url = new URL(`/api/v3/store/carts/${opts.cartId}/payfast/checkout`, process.env.SPREE_API_URL);
  url.searchParams.set("payment_method_id", String(opts.paymentMethodId));
  url.searchParams.set("return_url", opts.returnUrl);
  url.searchParams.set("cancel_url", opts.cancelUrl);

  const res = await fetch(url, {
    headers: {
      "X-Spree-Api-Key":     process.env.SPREE_PUBLISHABLE_KEY!,
      "X-Spree-Order-Token": opts.cartToken
    },
    cache: "no-store"
  });

  if (!res.ok) throw new Error(`PayFast checkout build failed: HTTP ${res.status}`);
  return res.json() as Promise<{
    process_url: string;
    fields: Record<string, string>;
    payment_id: number;
    m_payment_id: string;
  }>;
}
```

## 2. Auto-submit form (client component)

```tsx
// apps/storefront/src/components/PayfastRedirect.tsx
"use client";
import { useEffect, useRef } from "react";

export function PayfastRedirect({ processUrl, fields }: {
  processUrl: string;
  fields: Record<string, string>;
}) {
  const formRef = useRef<HTMLFormElement>(null);
  useEffect(() => { formRef.current?.submit(); }, []);
  return (
    <form ref={formRef} action={processUrl} method="POST">
      {Object.entries(fields).map(([k, v]) => (
        <input key={k} type="hidden" name={k} value={v} />
      ))}
      <noscript>
        <button type="submit">Continue to PayFast</button>
      </noscript>
      <p>Redirecting to PayFast…</p>
    </form>
  );
}
```

## 3. Wire into your checkout page

After the customer picks PayFast and you've created the Spree::Payment via the standard `POST /api/v3/store/carts/:cart_id/payments`, call the gem's endpoint and render the redirect:

```tsx
// in your checkout payment-step component (server component)
const data = await getPayfastCheckoutData({
  cartId,
  cartToken,
  paymentMethodId: selectedMethod.id,
  returnUrl: `https://${process.env.NEXT_PUBLIC_SITE_HOST}/order-placed/${cartId}`,
  cancelUrl: `https://${process.env.NEXT_PUBLIC_SITE_HOST}/checkout/${cartId}`
});

return <PayfastRedirect processUrl={data.process_url} fields={data.fields} />;
```

## 4. ITN webhook is unchanged

PayFast's ITN servers POST directly to `https://YOUR_RAILS_HOST/payfast/itn`. That URL must be publicly reachable. The storefront is not in the loop for the actual payment confirmation — Rails marks the payment complete and Spree advances the order state.

## Local dev

For ITN to reach your Rails app from PayFast's sandbox, expose port 3000 via ngrok:

```bash
ngrok http 3000
# then in config/environments/development.rb:
Rails.application.routes.default_url_options = { host: "<subdomain>.ngrok.io", protocol: "https" }
```

The gem reads `default_url_options[:host]` to build the `notify_url` it sends to PayFast.
