# Encryption

The application uses [ActiveRecord Encryption](https://guides.rubyonrails.org/active_record_encryption.html) to encrypt sensitive data.

Application-level encryption ensures that we reduce the risk of leaking PII information should
the database ever be compromised.

## Encryption keys

Rails encrypts data using a key that is stored outside of version control. In deployed environments
we use the RAILS_MASTER_KEY environment variable to pass the key to the application.

For local development, the key is stored in `config/master.key`. This file is not encrypted, so it
should be kept secret.

### Accessing the key

To gain access to this key, you can call `make dev print-keyvault-secret | grep RAILS_MASTER_KEY` and
then copy the value from the output to your local `config/master.key` file.

### Rotating keys

There may be a reason to rotate the encryption key in the future. See [this guide](https://guides.rubyonrails.org/active_record_encryption.html#rotating-keys) for the details.

ActiveRecord Encryption supports a list of keys. It uses the last key in the list for encrypting data
and will try all the keys in the list for decrypting until one works.

To add a new key to the list, make sure you have the correct value set in `config/master.key`. Then...

```bash
bin/rails credentials:edit
```

Add a new key to the list and then save the file. This will mutate the `config/credentials.yml.enc` file.
Commit these changes to the repo and deploy.

## Key derivation digest

Rails 7.1 changed the digest used to derive encryption keys from SHA-1 to SHA-256. Production's encrypted columns were written under SHA-1, so they have to be rewritten before the old digest can go. The move is tracked on [board issue #443](https://github.com/DFE-Digital/teaching-record-team-project-board/issues/443).

Keys are now derived with SHA-256. `config/application.rb` keeps one override:

```ruby
config.active_record.encryption.support_sha1_for_non_deterministic_encryption = true
```

That registers a SHA-1 previous scheme, which carries the non-deterministic columns: `TrnRequest#first_name`, `#last_name`, `#ni_number`, `#previous_first_name` and `#previous_last_name`, plus `Console1984::Command#statements` and `Audits1984::Audit#notes`, which the console1984 and audits1984 gems encrypt. They decrypt under either digest while it's set.

It does nothing for the deterministic `TrnRequest#email`. Rails only attaches a previous scheme to an attribute whose determinism matches, so email has no fallback and must be rewritten. Until its row is converted, reading it raises `ActiveRecord::Encryption::Errors::Decryption`, and a `where(email:)` lookup misses that row with no error. The mailers, the Zendesk jobs, the TRN request export and the support pages all read it.

PBKDF2-HMAC-SHA-1 isn't broken, and the collision attacks that retired SHA-1 for signatures don't apply to key derivation. This is modernisation rather than a live vulnerability.

### Converting the data

```bash
make test railstask TASK=pii:re_encrypt
make test railstask TASK=pii:verify
make test railstask TASK=pii:check_lookups
```

**Run the conversion with users kept off the app.** Put the service behind the [maintenance page](maintenance-page.md) before the SHA-256 code deploys, and keep the worker from processing jobs until every row is converted.

`railstask` ties the task to your terminal session, which is fine for verification and for small environments. In production, run the conversion detached in the worker pod, as the runbook on the ticket describes, so a dropped connection can't stop it mid-batch.

`pii:re_encrypt` rewrites every encrypted column under the current digest, in batches of a thousand rows, one transaction per batch. Each batch logs its rate and the arguments to resume with, so an interruption is recovered by copying `pii:re_encrypt[TrnRequest,12345]` from the log. Rerunning it is safe: it writes the same plaintext back, though the non-deterministic columns get fresh ciphertext each pass. It writes with `update_columns`, so it runs no callbacks and leaves `updated_at` alone.

A value written before its column was encrypted is still plaintext. The application can't read it, and `pii:verify` counts it. `pii:re_encrypt` recognises a value that isn't an encrypted message at all and encrypts it. A value that's an encrypted message but readable under neither digest, such as one written with another environment's keys, stops the run. So does a value that decrypts to more ciphertext, because it was encrypted twice and writing it back wouldn't change that. The error names the row and the cursor that skips it. The rows before it are kept. A skipped row stays on SHA-1 in every column, so it has to be put right by hand before the override comes out.

`pii:verify` reads every encrypted column through a type with no previous schemes and exits non-zero if anything fails, so it answers whether these rows would survive the override being removed. It builds that type itself, because the models' own types have the SHA-1 fallback and would report success right up until the override goes. It also fails a value that decrypts to more ciphertext, because a value encrypted twice reads cleanly. Console commands and audit notes are exempt from that check in both tasks: they're text people typed, and can quote ciphertext copied from a column.

`pii:check_lookups` reads one random row of each model through the application's own types, and finds a TRN request by its own email. It prints only whether each step worked, never the values, so it's the check to use where `rails console` hides decrypted values.

The application stores key references (`store_key_references`), so each message names the derived key that wrote it. A SHA-1 value names a key the current digest doesn't derive, so reading it fails before any decryption is tried.

No index covers an encrypted column, so a converted row can't collide with another.

The override comes out once `pii:verify` reports nothing in production.

This is all specific to Active Record encryption. `active_support.key_generator_hash_digest_class`, which signs session cookies, moved to SHA-256 in the Rails 7.0 defaults and isn't pinned.
