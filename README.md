# PayTrail

An offline iPhone expense ledger for personal and business use. PayTrail records user-entered outcomes. It cannot move funds or verify payments.

Development happens on [develop](https://github.com/KitechRW/paytrail/tree/develop). Keep real payment details, screenshots and credentials out of public issues and commits.

## Use the ledger

PayTrail runs on iPhone with iOS 17 or later. Add an expense from New, enter a whole RWF amount, payee, purpose and category, then save as Pending. Review the saved entry, complete payment independently and save the outcome manually. Net spending includes successful expenses and transfer fees, less refunds and reversals. Tap a category or subcategory in Insights to inspect its supporting transactions.

No backend or remote analytics. SwiftData stores one local ledger snapshot, including receipt images (2 MB each). Saving rewrites the snapshot, so large collections of receipts may slow down saves. Device backups can include this data. Keep an encrypted copy of your exports before reinstalling. JSON restore replaces only the selected workspace after a preview and confirmation. Use Export PDF in Overview, Transactions or Insights to save the filtered report, including income and spending totals. Reports abbreviate long labels and omit receipts, references and notes. JSON is reserved for backup and restore in Settings. Keep a separate copy in a location you can access from another device, and keep the password separately. A file stored only on a lost iPhone cannot help you recover.

### Privacy and accounting

Settings → Security and privacy lets you require Face ID, Touch ID or the device passcode when opening PayTrail. Authentication starts automatically on launch and after the background lock delay. Canceling leaves PayTrail locked until you retry or reopen it. PayTrail covers its main view while inactive. Account and phone numbers are masked in lists by default. Review the full destination before calling. The shared **Hide amounts by default** setting controls Personal overview totals, balances, Quick Pay balance warnings and Business overview sales/collections. Security and privacy is available in both workspaces. The eye buttons temporarily override that default for the current session (without modifying Settings); it resets on backgrounding, workspace change or changing the default.

New JSON backups use AES-GCM with a random salt and a key derived using PBKDF2-HMAC-SHA256 (600,000 iterations). Use a unique password of at least 12 characters and store it separately. Forgotten backup passwords cannot be recovered. Legacy Personal plaintext JSON imports remain available; Business accepts only its encrypted format. Device authentication is required to export, replace data or erase the ledger. Exported PDFs are unencrypted.

Record both legs of an own-account transfer using Transfer on the sending account and Transfer in on the receiving account. Only their fees count toward spending. Incoming transfers are excluded from ordinary income. The app never assumes that a transfer destination belongs to you. For money returned, choose Refund or Reversal on the incoming receipt or enter the credit manually. A reversal requires a matching successful expense at the same institution. Use the amount actually returned. Linked returns cannot exceed the original cost. Gross charts show spending before credits. Net totals apply credits on the day received.

Estimates apply later successful entries without reported balances to the latest timestamped receipt for each institution. Incomplete records can make estimates inaccurate. Date-only anchors and conflicting balances do not produce estimates. SMS labels identify data entered from a message and do not establish authenticity.

### USSD

In Settings → Payment templates, open the eKash row for the funding account. MTN MoMo uses a verified `*182*` template containing {amount} and {recipient} once each. Bank of Kigali offers the built-in `*334#` menu and the eKash shortcut. Quick Pay keeps Pay above the keyboard. For the BK shortcut, tap Pay to review the recipient and amount and enter the PIN in a confirmation sheet. Cancel to return without recording a payment. The iOS Call prompt and history may expose a shortcut PIN. Use the BK menu instead to avoid putting it in the dial string. Save only placeholders in templates. Review restored templates before use.

Use Overview → Quick Pay to initiate payments. New Transaction records manual entries or reviews a pasted receipt. It never opens Phone.

## Build

On macOS with Xcode and Homebrew:

    brew install xcodegen
    xcodegen generate
    open PayTrail.xcodeproj

Choose your signing team and a unique bundle identifier for physical-device builds. To check the Foundation domain layer on macOS or Linux:

    swiftc PayTrail/Ledger.swift Tests/main.swift -o /tmp/check && /tmp/check

Pull requests run ledger checks and a simulator compile. Pushes to develop and main also build an unsigned iPhone IPA and SHA-256 file in Actions. Download the artifact, unzip it and run shasum -a 256 -c on the .sha256 file. Sign the IPA for your own device before installation. Version tags beginning with v create public GitHub releases.

Optional Drive delivery runs on trusted develop/main builds only. Set PAYTRAIL_FOLDER_ID as a repository secret and allow access to GDRIVE_RCLONE_CONFIG or, as a fallback, KITECHTV_RCLONE_CONFIG. The first remote in the selected config is used. A shared credential carries its full Drive permissions, even when the upload folder is restricted. Limit organization secret access to selected repositories and review workflow changes. Set the Actions variable PAYTRAIL_DRIVE_UPLOAD to true to enable delivery. The job copies versioned and latest packages with checksums. It never receives ledger data. Protect branches and review workflow changes before enabling secrets.

## Physical-device checklist

Test offline creation, inline categories, relaunch, receipt selection, duplicate, archive and reassignment. Check that only successful entries affect net spending. Check large text, VoiceOver, reduced motion, the single iOS Call prompt and cancellation of Phone handoff. Export and restore a disposable ledger and confirm invalid backups leave existing records intact.

## MoMo, BK and Equity balances

PayTrail tracks one account per institution. Only import receipts for that account. Receipts without your account digits are grouped with the tracked account, including previously saved receipts. An incoming receipt that omits the balance does not erase the last reported value. When an existing ledger contains several distinct account suffixes for the same provider, choose one under Settings → Tracked accounts. Other numbered receipts are preserved in backups and excluded from the tracked totals. A different incoming suffix is blocked. Two accounts ending in the same four digits cannot be distinguished.

Equity supports outgoing RWF transfers with service and SMS charges, incoming named deposits and incoming eKash alerts. Check the institution for eKash because the message may omit it. Transaction amounts and fees use whole RWF. Balances preserve hundredths. Date-only receipts use the Kigali calendar day. If same-day balances conflict, enter the known time from Messages. A receipt without a balance does not replace an earlier balance. Account filters apply to charts, transactions and PDF reports.

 Paste a single SMS, review the direction and category, select Successful and save. The source and timestamp come from the receipt. Import order and spending filters do not change which balance wins. Removing a receipt or changing its status rolls back to the next eligible snapshot. No live account connection is used. Balances are included in encrypted backups. Older entries without snapshots cannot supply a balance.

Supported English formats include MoMo transfers, merchant payments, incoming deposits and remittances, Y’ello partner transactions, and completed BK mobile and USSD transfers including eKash. Unprefixed partner messages without a merchant code and BK transfers default to Transfer. Check the direction before saving, particularly for payments to a business. Each side of a wallet top-up has its own receipt and balance. Transfer charges stay on the entry and are excluded from expense-only totals.

## Review a confirmation

BK domestic transfers denominated in USD retain their original USD amount and exact RWF balance. Only RWF charges enter spending totals. Settings → Exchange rate defaults to 1,500 RWF per USD. Each new transfer keeps its estimated conversion at the saved rate.

In Messages, copy a single English RWF transfer or payment confirmation. In PayTrail open New and use Paste under MoMo, BK or Equity SMS. Recognized confirmations default to Successful and supported failure notices default to Failed. Check the sender and details, choose a category and save. Failed imports do not contribute to spending or balances. Check for a pending manual entry first to avoid counting it twice. Incoming receipts default to Income and outgoing transfers to Expense. Choose Transfer for movement between your own accounts. Recognized fees are stored separately. Successful expense totals include the amount plus the fee once. The payment code always uses the original amount. Older fee notes are left unchanged. Dates in the supported timestamp format use Kigali time. Other messages can default to the current date.

### Local SMS imports

In Apple Shortcuts create a personal **Message** automation. Choose a trusted provider sender and a specific receipt phrase like “RWF transferred to”. Select **Run Immediately** if available. Add PayTrail’s **Import payment SMS** action and set **Message content** to the incoming Shortcut Input’s Content. Repeat for the receipt types you use. Never forward PINs or security codes. iOS may require unlocking.

**Import payment SMS** queues parsed fields locally without saving the SMS body. When active and unlocked, PayTrail automatically records supported receipts and links unique pending Quick Pay matches. Ambiguous receipts stay in review. To opt out, enable **Settings → SMS imports → Review every SMS**. SMS text cannot authenticate the sender. **Review M-Money confirmation** still opens a single unsaved receipt.

For history, use **Choose SMS file** with UTF-8 text (one complete SMS per line) or a JSON array of SMS strings, up to 500 messages and 2 MB. Review the preview before saving. PayTrail cannot read the iPhone Messages inbox or extract an Apple backup. The original file stays where you selected it. Clearing all data clears the local queue. Restoring a backup preserves the review preference.

The parser runs locally and does not authenticate the sender. Never pass PINs, passwords, OTPs or unrelated texts. PayTrail does not save raw messages. Matching transaction IDs are blocked. For transfers without an ID the fallback checks the same reference, amount, direction and timestamp, so edits or missing fields can prevent a match.

## Moto transactions

Select Transport → Moto using Quick Pay’s category and subcategory pickers; create Moto inline if needed. Check the selected method, enter the driver’s phone number or merchant code and choose a fare. Pay saves a pending expense before opening Phone. If you cancel the call, mark the ride Cancelled or leave it Pending for reconciliation.


Paste a confirmation on the pending Moto screen, from New or through Shortcuts. A matching pending or successful ride can be updated after review. The payment method, outgoing amount and normalized recipient must agree, and the SMS timestamp must be within two minutes before or thirty minutes after the ride record. Check the suggested ride before confirming. The ledger keeps its original ID, receipt and classification. Choose a different transaction only for a genuinely separate payment.

MoMo eKash receipts with a destination institution and no recipient number can be saved without an account. Shortcuts can link a transaction ID to one pending Quick Pay with the same route and amount within five minutes of initiation. Conflicting matches require review. The balance belongs to MoMo.

## Payment methods and recipients

Quick Pay supports MoMo Code, MoMo Transfer and eKash from MTN MoMo or Bank of Kigali. MoMo Pay (Popup) is available through pasted receipts only. Filter by eKash and account to isolate a funding source. For BK, verify the recipient, amount and SIM before calling. The direct shortcut uses a masked 4–6 digit PIN for this payment. Calling may transfer funds immediately. PayTrail clears the field before handing off to Phone. The dial string includes the PIN and iOS may display or retain it. Choose **Open BK menu** to enter the PIN directly in the bank menu via `*334#`. Paste the BK SMS to reconcile the pending transfer.

In **Settings → Tracked accounts → My eKash recipients**, add each of your own receiving numbers. A new outgoing eKash payment counts as an expense including fees unless the normalized recipient matches a saved number exactly. Only fees count for transfers between your accounts. Receipts without a recipient retain a linked Quick Pay classification or default to Expense. Edit Direction manually for exceptions or older entries. Removing a number leaves saved entries unchanged. Full numbers are included in backups.

Check the outgoing SIM in Phone. No sending line setup is needed.

Use **Contacts** beside Recipient to search the iPhone contact picker and tap a Rwandan mobile number. PayTrail uses only the selected number. Check it before paying. Quick Pay keeps a selected eKash route or switches from MoMo Code to MoMo Transfer.

Recent recipients fills a selected successful outgoing payment from the same route. Check the recipient before calling. Local format checks accept Rwandan mobile numbers (including +250), 4–8 digit merchant or eKash codes and 12–15 digit eKash accounts. They cannot verify ownership. SMS imports use visible numbers, including the credited account on BK receipts. Masked numbers are never reconstructed. Recipient details are included in JSON backups.

## Business capture

Business Overview and Transactions share the same period choices as Personal (including custom dates). Sales history supports search and filters, and groups records by date. Business Insights opens from Overview and includes trends, sales/collections, recorded staff and service performance, item breakdowns and a dotted Sales and Collected chart with hour, day, month or year buckets depending on the shared period filter. The period breakdown uses exactly those same selected records, and repayment collections stay on their actual receipt dates. Export a filtered PDF from Business Overview, Transactions or Insights; PDF reports are unencrypted and require device authentication. Sales use sale dates, collections use actual receipt dates even for older sales, and current outstanding credit from sales in the period is shown only when nonzero. The unfiltered credit register remains accessible from Transactions → Sales. Overview shows only low/unverified stock and up to ten recent transactions in the period.

Business Settings → Backup and restore provides password-protected Business export, import preview and authenticated clear. Business backups use a distinct authenticated encryption format, preserve the entire BusinessBook (products, services, stock/activity, sales, legacy and linked credits, payments, customers, team, default staff, catalog activations, expenses and their supporting receipt images and edit/void history, and unassigned receipts), and never replace Personal. Import accepts encrypted Business files only and shows a preview before explicit replacement; invalid files and wrong passwords leave records unchanged. Clearing requires explicit confirmation and device authentication, resets only the Business snapshot and transient Business capture queue, and preserves Personal data/shared privacy preferences. Both workspace headers now show a Personal or Business indicator, with Overview as the screen title. The automatic backup test exercises synthetic mixed-service/product sales, repayment history, stock, catalog activation, unassigned receipts, legacy credit, cross-workspace rejection, and invalid or tampered files.

The Business menu always displays **Catalog**. Enable Sell products and/or Sell services in Business Settings → Catalog; existing snapshots infer enabled types from their catalog items. If both are enabled, Catalog has separate Products and Services sections with independent Search or add product/service fields. The inline plus appears only when there are no matching items; there is no separate catalog add button. Disabling a type hides its workflow without deleting its items, sales or credit history. Only enabled products show stock controls. Services can be sold immediately, have optional duration, show service-specific revenue and sales history, and have no stock controls. A service is added as a single line with an editable price and optional performer, not a quantity field. Existing items retain their type to protect historical records. Open a product for its details,
edit its metadata, receive stock or make a stock adjustment. Use **Bulk stock receive** to receive
multiple products in one save. Receiving adds to the recorded quantity. Adjust stock from an
individual product to set its actual physical quantity, clear earlier pending-stock flags and
record a required reason (and optional details; Other requires details). The entire receive batch
is validated before saving. Search the item name in the catalog or New sale; a plus appears alongside the search field only when there are no matches. Bulk stock receiving searches stock-tracked products only. New products or services created during a sale are saved together with that sale; new products in a bulk receive are saved together with the batch.

New sale, product, stock and edit forms open as dedicated screens within the Business navigation stack, keeping the shared bottom navigation visible. Open a sale to see its items, totals, payment status and receipts. Unpaid Credit or unconfirmed MTN MoMo sales may be edited for customer, recorded-by or date metadata, or cancelled with a reason if original stock deductions can be reversed safely. Amounts, line items, stock, payment references and paid or partially paid sales are protected. Cancellation retains the sale and audit history, restores only proven deductions, and excludes the sale from active totals and credit; later physical counts or missing audit evidence can block cancellation. Products must have zero verified stock and no pending sale before removal; never-used items can be deleted, while items with sales or stock history are archived and may be restored. Archived items are not available for new sales.
Item activity records new creation, metadata edits, receipts, reasoned adjustments and sales (including service sales with no stock change) with
the selected local team member and time; the person's recorded name remains even if their
team profile changes. Existing products without history start recording new activity without
inventing older events. Team labels are attribution, not authenticated identity.


Business has a separate local sales and stock book. Staff can text this format by SMS or WhatsApp:

    SALE REPORT
    Reference: SHOP-20261228-001
    Date: 2026-12-28 14:30
    Customer: Aline
    Recorded by: Jean
    Items: Cement x 2; Nails x 1
    Total: RWF 20,000
    Payment: MTN MoMo

In Business → Sales, paste the copied report or run **Capture shop sale report** from a Shortcut that receives shared text. Use a distinct reference for every actual sale and the local sale date/time (not when the message is sent). PayTrail prevents a repeated reference from recording another sale, even after cancellation or backup restoration. Older reports without a reference and time require explicit review and confirmation; identical items and prices may represent genuinely different sales. PayTrail parses it locally and checks products or services, quantities, prices, staff member who recorded it and calculated total before saving. Reports also accept Recorded by or Cashier in place of Seller, and an optional Served by field for services. Unknown items can be added with their type during review. For mixed reports, use `Haircut @ 5000; Manicure @ 8000; Shampoo x 1 @ 3000` in Items; no quantity is needed for a single service. Previously supported `Haircut x 2 @ 5000` remains valid, and its reported session count is preserved. If the reported total differs from the item total, correct the line prices or quantities before saving. For a WhatsApp Share Sheet, create a Shortcut that receives text and passes it to PayTrail’s **Capture shop sale report** action; iOS does not let PayTrail read WhatsApp directly.

Business Settings → Team holds the names used to attribute sales. Choose a default seller for sales entered on this phone. A staff report whose seller does not match a team member must be assigned during review. Team names are labels, not sender authentication. New Sale uses products or services; a missing item can be added inline. Products have selling price, unit, purchase cost and low-stock threshold (defaults to zero). Services have a price and optional duration; existing service metadata is preserved. The staff member recording the sale is labeled Recorded by; Served by can be assigned per service line and defaults to the recorder. Sale totals use product quantities and service line prices; imported multi-session reports preserve their original quantities.

When a sale exceeds recorded stock, you may correct the available quantity in the sale form or save the sale with **Stock needs update**. Business Overview keeps a reminder until the product is physically counted. An unverified stock figure is not presented as confirmed. Receiving stock and counting existing stock are separate actions.

A credit sale requires a named customer. Recent customers and the system Contacts picker can fill names and phone numbers. Business → Transactions → Sales → Customer credit register keeps outstanding and settled credits permanently, including earlier credit sales that have no linked customer ID. Open any credit to record partial cash repayments, paste an MTN repayment receipt for review, and view original sales plus dated repayment history. Sales use a compact green Credit badge only for credit payments; paid and outstanding amounts remain visible in credit details. Paste an incoming successful MTN MoMo receipt in Transactions → Sales to match a recent sale awaiting payment or an existing customer credit. A single strong match may be applied automatically; ambiguous receipts require a choice, and unmatched receipts can be kept for later. Payment SMS never creates an additional sale. Transaction IDs prevent duplicate application.

## Business expenses and estimated profitability

Use **New → Expense** to record actual paid operating expenses or purchases of inventory for resale. Set the date, amount, category, payee, payment method and recording staff member; add an optional note and supporting receipt image (up to 2 MB). Transactions has All, Sales and Expenses sections with search and filters. Open an expense for details; edits and voids require device authentication and retain previous details, original supporting receipts and attributed activity. Voided mistakes are excluded from totals, not deleted. Recording an expense does not move money or change stock quantities.

Overview and Insights show estimated profit for the selected period: recorded sales revenue, less the captured purchase cost of products sold, less paid operating expenses. Inventory purchases are separate cash outflows, not an additional profit deduction; receive quantities separately in Catalog. Catalog prices and costs can change later without altering a sale's captured purchase cost. Services have no inventory cost; record consumables and other service costs as expenses. Older sales and delayed reports without a known historical product cost make profit incomplete; the app never substitutes today's cost or treats unknown cost as zero. Receipts/collections retain their actual payment dates, distinct from recorded sales revenue. Dotted charts, interval breakdowns and period PDF reports follow the selected dates. This is an estimate for owner-operated shops, not full accounting, tax reporting or inventory valuation.

### Individual documents

All four PDF layouts are single-page A4 summaries. Individual records retain core details including amount, status, references, category and purpose; extreme custom text may be shortened with a visible notice. Sales receipts and period reports show a bounded selection of rows, complete matching totals, and explicit omitted-record counts where needed. Full records remain available in the app; encrypted backups are unaffected. The automatic layout guard checks that each renderer begins exactly one page, and PDFKit rendering regression tests are available with the on-demand iOS suite.

Open a Business sale or individual payment (including credit repayments) to save or share a device-authenticated PDF. Paid and partially paid sales produce receipts for their recorded paid amounts; unpaid or cancelled sales produce sale records instead. The selected payment receipt shows its actual allocation rather than the original transfer's amount. These local records are not fiscal invoices or independent payment confirmations. Customer phone numbers and purchase costs are omitted; PDFs include payment references and are unencrypted.

In Personal, open a transaction and choose Save PDF or Share PDF for an Expense Record or Transaction Record. It is a self-recorded summary with status, amount, date, category, purpose and selected identifiers using the number-masking setting; not official payment proof. Raw receipt images, private notes and account balances are excluded. Both exports require device authentication.

## Quick Pay and spending trends

Under the balances, tap Paste message to review a copied confirmation or Quick Pay to initiate payment. Choose eKash → Pay from → MTN MoMo or Bank of Kigali, then select a template for that source. Both accept the same mobile and account formats. For a custom template previously saved as MTN MoMo Transfer, edit its method to eKash in Settings and verify its code before paying. Verify the generated code and SIM. Pay saves a pending transaction before opening Phone. New payments use Other when available. Review a matching SMS to update the existing entry.

Quick Pay shows compatible payment methods as you enter a recipient. Choose a method to use its default template or tap Change template for alternatives. Set defaults in Settings → Payment templates.

Personal starts with a short, editable catalog: Food, Transport, Home, Health, Insurance, Education, Giving, Personal, Care, Digital, Leisure, Work, Finance and Other. Home includes cooking fuel; Giving includes tithes, offerings, gifts and social funds; Personal includes Hair & beauty and Hygiene. Older ledgers and restored backups receive missing defaults once. Existing custom categories and transaction IDs, amounts, dates, receipts, notes, tags, and category pins remain intact. Clearly equivalent legacy entries move to their matching category/subcategory (such as Software to Digital → Software); ambiguous or custom classifications remain where they were. Unused superseded legacy categories are archived, not deleted. Review and manually reclassify them if desired.

Quick Pay and New transaction use contextual category and subcategory pickers. Tap a category or subcategory row to expand its contextual search; only one details panel opens at a time. Recent choices come first; use Browse all or search within the selected category. Pin shortcuts and selected tags use compact horizontal rows. If the search has no match, tap the inline plus to create and select the new name. The plus stays hidden for matching names, including archived ones; use the pencil in search or Browse all to rename, archive, restore or remove categories. Subcategories belong to the selected category. Quick Pay keeps pinned shortcuts; tap the pin icon beside a category or subcategory to pin or unpin it, or use the pin beside a pinned shortcut. Swipe right on a transaction is also supported. The purpose is editable directly in the compact Payment details card, with a reset to the automatically selected category name; no Customize step. Choosing a category preserves the payment method, funding source, template, recipient, amount and any custom purpose. Old template-specific pins for the same category appear once. JSON backups include categories and pins. Optional tags add reusable context across categories (for example #work or #family). Add or remove tags inside Quick Pay and New transaction, search or browse existing tags, and create a new tag using the inline plus when nothing matches. Tags are stored with the transaction and included in backups; the category and payment method remain independent. Filter Transactions or Insights by tag, search by its name, and export the same filtered PDF. Exported PDFs include tags and are unencrypted.

Today and Yesterday follow device-local dates. This week and Last week start on Monday. Overview keeps the account and spending snapshot, payment actions and the latest ten records. View all opens Transactions. Open a saved transaction for its read-only summary, then Edit for a dedicated editing screen; the New screen retains its draft across tab changes. Open Insights for the interactive gross-spending chart, income versus expenses, category/subcategory breakdown and dotted income and gross-spending comparison. Comparison follows the selected period and all other filters, switching between hourly, daily, monthly and yearly intervals. Touch the trend chart to inspect a time interval. PDF reports use the selected period and filters.

### Payment references

Transaction search includes the provider transaction ID, ET ID, optional payment reference and MoMo merchant code. A merchant code keeps its leading zeros. Transaction and external IDs are never used as payment destinations. Re-pasting an older SMS with the same provider ID, amount, time and payee can fill missing references on the existing record after review. Completed \`*164*S*\` Y’ello popup receipts default to MoMo Pay (Popup) expenses for every merchant. Yego only suggests Transport. Re-pasting a matching older default MoMo transfer opens a correction for review before saving. No merchant code is inferred from the prefix. Check the direction and category before saving.
