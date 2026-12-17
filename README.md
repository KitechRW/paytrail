# PayTrail

An offline iPhone expense ledger for personal and business use. PayTrail records user-entered outcomes. It cannot move funds or verify payments.

Development happens on [develop](https://github.com/KitechRW/paytrail/tree/develop). Keep real payment details, screenshots and credentials out of public issues and commits.

## Use the ledger

PayTrail runs on iPhone with iOS 17 or later. Add an expense from New, enter a whole RWF amount, payee, purpose and category, then save as Pending. Review the saved entry, complete payment independently and save the outcome manually. Only Successful expenses contribute to spending. Tap a category to inspect the supporting entries.

No backend or remote analytics. SwiftData stores one local ledger snapshot, including receipt images (2 MB each). Saving rewrites the snapshot, so large collections of receipts may slow down saves. Device backups can include this data. Keep an encrypted copy of your exports before reinstalling. JSON restore replaces everything after confirmation. Use Export PDF in Overview or Transactions to save the filtered report. Reports abbreviate long labels and omit receipts, references and notes. JSON is reserved for backup and restore in Settings. Choose On My iPhone for offline access.

### USSD

Settings accepts a provider-confirmed template with numeric menu segments, {amount} and optionally {recipient}. Leave uncertain routes blank. Never enter credentials, PINs or secrets in any field. Templates are also included in backups. Review imported templates before use.

Copy code uses the local pasteboard with a two-minute expiry. Paste in Phone, verify the recipient and amount, and follow your provider's instructions. Copying cannot verify or record a payment.

The experimental Settings toggle adds **Try in Phone**. It requests a standard tel URL with the trailing hash encoded after explicit confirmation. [Apple documents restrictions on star and hash characters](https://developer.apple.com/library/archive/featuredarticles/iPhoneURLScheme_Reference/PhoneLinks/PhoneLinks.html). A successful URL open cannot confirm dialing, a USSD response or payment. Test on a physical phone with a carrier-confirmed nonfinancial query before relying on this behavior. Cancel if the displayed code differs. PayTrail does not read responses or retry.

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

Test offline creation, inline categories, relaunch, receipt selection, duplicate, archive and reassignment. Confirm that only successful expenses affect totals. Check large text, VoiceOver, reduced motion, clipboard expiry and cancellation of Phone handoff. Export and restore a disposable ledger and confirm invalid backups leave existing records intact.
