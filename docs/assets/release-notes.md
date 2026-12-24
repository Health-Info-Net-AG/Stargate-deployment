## v1.3.1

*Released on 24 December 2026.*

This maintenance and security release addresses a vulnerability and updates several underlying components to improve the security, stability and reliability of HIN Gateway.

### What's improved

- **Security:** Updated Keycloak to address CVE-2026-127227.
- **Component updates:** Updated several underlying services and dependencies, including Keycloak, SeaweedFS, NATS, and other infrastructure components.

### Important information

We recommend updating all HIN Gateway installations to v1.3.1 to ensure the latest security patches are applied.

The update can be performed directly through the HIN Gateway Dashboard. 


## v1.3.0

*Released on 16 December 2026.*

With this release you'll get improved system monitoring, logging and email compatibility, plus several stability and usability improvements to HIN Gateway.

### What's new and improved
* **System health checks:** can now be performed directly from the HIN Gateway Dashboard, with results displayed in the interface.
* **Improved logging:** Enhanced system logs provide better visibility into gateway operations and simplify troubleshooting.
* **Component updates:** Updated underlying dependencies and tools to improve system stability and reliability.

### Fixes
*  **Email compatibility:** Fixed an issue that affected the processing of emails with an empty sender address. This means better compatibility with on-premises email servers and handling of automatic replies.
* **Secure email delivery:** Fixed an issue affecting S/MIME-encrypted emails sent to multiple recipients within the same domain.
* **Certificate management:** Improved certificate filtering and pagination in the HIN Dashboard.
* **Logging:** Adjusted logging severity for missing certificates to reduce unnecessary error messages.

## v1.2.0

*Released on 1 December 2026.*

This release introduces new domain and certificate management capabilities, scheduled updates, support for larger email attachments, and improvements to security and email processing.

### What's new and improved

- **Domain management:** Domains can now be removed directly from the HIN Gateway Dashboard.
- **Certificate management:** Domain certificates can now be renewed, revoked and reissued directly from the Dashboard.
- **Scheduled updates:** Software updates can now be scheduled through the HIN Gateway Dashboard.
- **Larger attachments:** Emails with attachments up to a total of 25 MB can now be sent through HIN Gateway.
- **Improved security:** Additional certificate validation helps ensure secure email communication.
- **Component updates:** Updated underlying services and dependencies to improve security and system stability.

### Fixes

- Fixed issues affecting DKIM signatures and email authentication.
- Improved email header handling to preserve the original formatting and order.
- Fixed an issue where certain emails from third-party applications were incorrectly rejected.
- Improved email validation and processing.
- Improved error handling during gateway configuration and activation.

### Important information

We recommend updating all HIN Gateway installations to v1.2.0 to benefit from the latest features, security updates and stability improvements.

## v1.1.8

*Released on 10 November 2026.*

This maintenance and security release addresses a Linux kernel vulnerability and updates several underlying components to improve the security, stability and reliability of HIN Gateway.

### What's new and improved

- **Security:** Updated the Linux kernel to address CVE-2026-98432.
- **Component updates:** Updated several underlying services and dependencies, including Keycloak, Stalwart, Caddy, NATS, Loki and other infrastructure components.
- **System maintenance:** Updated container images and base operating system components to incorporate maintenance and security improvements.

### Important information

We recommend updating all HIN Gateway installations to v1.1.8 to ensure the latest security patches are applied.

The update can be performed directly through the HIN Gateway Dashboard. No manual VM image download is required.


## v1.1.7

*Released on 14 October 2026.*

### What's new and improved

- Outbound relays can now authenticate with a username and password for each domain.
- Inbound relays can now authenticate with a username and password for each domain.
- Outlook confidentiality label: Emails marked as confidential in Microsoft's sensitivity label field are now delivered through HIN Mail with encryption to non-HIN members.
- Time synchronization: HIN Gateway now uses NTP to keep its clock in sync with trusted time servers. NTP can be configured in the dashboard.
- Log forwarding: Logs can now be sent to Loki using an API token.
- Migration from v0.5.x: A migration script exports the S/MIME key and certificate when moving from v0.5.x to v0.6.x or above.
- Network defaults: The default DNS server is now 8.8.8.8 (previously 1.1.1.1). The DNS server can be changed during configuration.

### Fixes

- Fixed repeated reboots (up to three in a row) after network settings were changed.
- Fixed an error during onboarding when the certificate import started before the Iris Agent sync had finished.
- Domains are now trimmed and converted to lowercase when added.
- Fixed the confirmation message after updating a peer.
- The new-version notification is now translated into all supported languages.

## v0.6.2

*Released on 24 September 2026.*

This hotfix release strengthens HIN Gateway security, corrects the Stalwart version and disables spam filtering.

### What’s new and improved

- Ships Stalwart v0.16.23, which works with the latest spam filter ruleset.
- Disables the spam ruleset and SpamFilter, so an upstream ruleset release can't break a pinned version.

### Fixes

- Updated spam filter handling in the provisioning script and improved error logging.
- Updated the Stalwart image to v0.16.23 and added a function that removes DNSBL servers.

## v0.6.1

*Released on 4 September 2026.*

This maintenance release strengthens HIN Gateway security, corrects email-header handling and improves update and migration guidance.

### What’s new and improved

- **Security:** Restricted external access to internal service ports and strengthened authentication settings and permissions.
- **Updates and rollback:** Added instructions for updating HIN Gateway and returning to a previous version, available in English, German, French and Italian.
- **Migration guidance:** Updated email checks before and after migration and added translations of the multi-domain guidance.

### Fixes

- Corrected the handling of HIN-specific email headers.
- Added the missing VMware data-disk image to the v0.6.0 downloads.

## v0.6.0

*Released on 31 August 2026.*

This release adds multi-domain migration support, domain-level relay configuration, email authentication (such as DKIM and ARC) and improvements to installation, security and stability.

### What’s new and improved

- **Multi-domain setups:** Multiple domains can now be configured or migrated to a single HIN Gateway. The updated guidance covers complete and phased migrations, including rollback scenarios.
- **Domain-based configuration:** Relay configuration per domain is now available.
- **Email authentication:** DKIM and ARC signing, as well as DKIM, ARC, SPF and DMARC verification, can now be configured for each domain. The required DNS records are shown directly in HIN Gateway.
- **Installation and migration:** Updated guidance now covers new installations, single-domain and multi-domain migrations, Exchange integration, mail routing, networking and TLS testing.
- **Appliance migration:** A documented process is available for moving an existing Docker Compose installation to the image-based HIN Gateway appliance.
- **Backup and restore:** Persistent data now uses a consistent location, with safer restore handling and warnings when backup and target versions differ.
- **Diagnostics and security:** Health checks, logging and diagnostic collection have been improved. Installation and recovery scripts now provide better protection for credentials and backup data.

### Fixes

- Improved first-time initialization of Vault and WireGuard settings.
- Improved service startup on slower virtual machines.
- Fixed edge cases affecting backup and restore operations.
- Fixed inaccurate health-check results and configuration fallback handling.

### Important information for appliance migrations

When moving an existing Docker Compose installation to the image-based appliance, follow the dedicated migration guide. Restoring a backup replaces all data on the target appliance. If its public IP address changes, HIN must update the central WireGuard registration.

## v0.5.3

*Released on 29 July 2026. Hotfix applied on 5 August 2026.*

This release improves email delivery, certificate handling, the dashboard and troubleshooting. There are no changes to SEAL.

### Hotfix, 5 August 2026

Fixed an issue in the certificate import process where the domain was not correctly linked to the corresponding HIN Gateway peer.

The fix was applied to the central services. Local virtual machine installations were not affected and did not require an update.

### What’s new and improved

- Separate relays can now be configured for senders and recipients.
- Emails to recipients outside the HIN network can be sent through the configured SMTP relay.
- The previous hourly email-processing limit has been removed.
- Sender and recipient matching has been improved for incoming and outgoing emails.
- Domain ownership is now checked before an S/MIME certificate is issued.
- Peer certificates can now be searched and sorted.
- TLS certificates can be generated directly from the dashboard.
- Search and pagination have been added to the peer overview.
- Searching through logs is now easier.
- A warning is shown when the private key has not been imported.
- Error messages and diagnostic information have been improved.

### Fixes

- Improved certificate selection when sending encrypted emails.
- Fixed the handling of encrypted messages signed with revoked or untrusted certificates.
- Fixed an issue with session refresh tokens.
- Fixed several errors in the setup and domain-management forms.
- Fixed country-code selection and field validation.
- Fixed an issue when regenerating an activation code.
- Fixed the processing of certain S/MIME signer information.
- Fixed missing connection information in tunnel delivery logs.
- Network settings are now correctly reset after the virtual machine’s IP address changes.

## v0.5.1

Our initial release.