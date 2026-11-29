# Trust

How the command and the runners come to trust the server, as far as it is built: the one-time codes and the slow tags in `gems/proof-domain`, the runner's key and the token encrypted to it in `lib/proof`, and the server's key and certificate in `lib/proof/server`. What a person and a runner can rely on is in [How Proof works](../../how-proof-works.md#trust-and-tokens), and the words, such as **one-time code**, **slow tag**, **fingerprint**, and **runner key**, are [the glossary's](../../glossary.md). The steps of signing in and of approving a runner, which use these pieces, were decided in [#17](https://github.com/setdef/Proof/issues/17), and building them is the work of [#66](https://github.com/setdef/Proof/issues/66) and [#68](https://github.com/setdef/Proof/issues/68).

## One fingerprint for the command, the runners, and Git

The server's key is an EC P-256 key, made with Ruby's `openssl`. Its fingerprint is the SHA-256 of the public key's DER, written as `sha256//` and its Base64, the form Git's `http.pinnedPubkey` takes, so the command, the runners, and Git can pin one fingerprint. A test compares the fingerprint with the pin that the `openssl` command computes for the same key.

## Slow tags

A new command or runner first meets the server over a network an attacker may control, and a fingerprint the server only sends proves nothing. Only the one-time code, which a person typed on both sides, links the two ends, and a code has 40 bits. So the proof is a slow tag: scrypt, keyed by the code, over the fields it binds. The codes' format, the commands, and what a person types stay as they are.

There are three tags, each over different fields, and `Proof::SlowTag`'s doc comments say who computes each:

- `T = scrypt(code, salt: "proof login", nonce, F)`, the sign-in tag, where `F` is the server's fingerprint. A fresh nonce for each sign-in code means no table can be built ahead of time.
- `J = scrypt(c, salt: "proof join", R)`, the join tag, over the runner's key `R`.
- `S = scrypt(c, salt: "proof server", F, R)`, the server tag, over the fingerprint and the runner's key, so a tag made for one runner's key never matches a request that carries another.

The tags keep these rules:

- Every salt field is length-prefixed, the label first, so fields whose boundaries shift give different bytes.
- The scrypt parameters (N=2^17, r=8, p=1, 32 bytes) are constants in Proof, never read from a server.
- Codes are normalized before scrypt and compared in constant time.

A forged tag needs the code. Searching all 2^40 codes for one tag takes about 10,590 years on one M1 Max core, at a measured 0.304 s and 128 MiB per tag, and each code lasts 15 minutes. A fresh salt per code stops any table built ahead of time. A relayed join request gets the attacker nothing it can read, because the token is encrypted to the runner's key.

An adversarial review of the first draft found that one salt per server allowed a table built ahead of time, and that a relayed join request handed over a runner's token. The nonce in `T` and the token encrypted to `R` are what fix them. The review's other findings are about the steps, in #17.

Options weighed:

- SPAKE2 (RFC 9382), bound to the TLS exporter (RFC 9266): it leaves no offline target at all. It lost because no maintained Ruby implementation exists. Proof would have to implement an elliptic-curve protocol itself on `OpenSSL::PKey::EC::Point`, whose constant-time behavior on every platform Proof ships to is unverified. Revisit this if a maintained implementation appears, or if measured GPU rates bring a code's search under hours ([#135](https://github.com/setdef/Proof/issues/135)).
- TLS with a pre-shared key: Ruby's `SSLContext` has no PSK support, and RFC 8446 says a low-entropy key can be searched from an observed handshake.
- An HMAC tag: 2^40 HMACs take about 38 days on one core.
- A fingerprint a person compares, or a longer code: people skip the comparison, agents can't make it, and a long code can't be typed from a text console.

## One-time codes and slow tags in the domain

The one-time code and the slow tags are in the domain gem. They hold rules of the check and no state, and they need only Ruby's `openssl`, which is part of the standard library the domain may load.

`Proof::OneTimeCode` reads a code as Crockford's Base32, in lowercase with no hyphen, so every way of typing one code is one value. It refuses any other text without repeating it, and its `inspect` leaves the characters out. How long a code works and how many wrong attempts void it are kept by the server that issued it, so the value holds neither.

Each tag is computed from a `Proof::OneTimeCode`, never from text, so a code is read before scrypt sees it. The fingerprint goes in as the bytes of its hash, and the runner's key as the bytes its join request carries.

`Proof::SlowTag::COST` holds the parameters, and no public method takes a cost. The private `TagMaker` computes the tags at the cost it holds: `Proof::SlowTag` makes one at `COST`, and `Proof::Testing::QUICK_TAGS` is one at a cost low enough for tests, which only the tests and the examples load.

A code and a tag each compare with `OpenSSL.fixed_length_secure_compare`. Each value checks its length when it is built, so the two sides of a comparison always have one length. `OpenSSL.secure_compare` would hash both first, to hide a length that isn't secret.

Options weighed:

- The code and the tags in `lib/proof`, behind a port of the domain: a port with one adapter and nothing to swap, since the domain may load `openssl`, and the domain's values would leave a code's comparison to each caller.
- A cost passed to each method, with `COST` as its default: any caller could pass another, a value a server sent among them.
- A test cost set in the process, by a variable or a method the tests call: the code that computes every tag would read it, in production too.

## The runner's token, encrypted to its key

`Proof::RunnerKey` is a runner's EC P-256 key, on the curve of the server's key. The runner makes one, and the server reads the public key from a join request. The server encrypts the runner's token to that key, so the token reaches nobody but the runner.

The token's encryption composes Ruby's `openssl`: an ephemeral P-256 key for the token alone, ECDH between it and the runner's key, HKDF-SHA256 over length-prefixed fields that hold a label and both public keys, and AES-256-GCM with a random nonce. A token encrypted to one key never decrypts with another's. A test decrypts a token encrypted by hand with the shared secret of RFC 5903's P-256 exchange, so the format can't change unnoticed.

Three traps:

- **OpenSSL reads more than one form of a key.** It reads PEM, a private key, a compressed point, and a curve's parameters spelled out. `RunnerKey.read` takes only the DER that `public_der` gives: it builds that DER from the key it read and compares it with the bytes it was given, whatever form the OpenSSL build writes a key back in, because `J` and `S` are over the bytes the request carried.
- **Ruby's `openssl` checks as few bytes of a GCM tag as it is given.** A tag cut to 4 bytes decrypted in a measurement, so `Proof::EncryptedToken` refuses a tag that isn't 16 bytes when it is built.
- **Ruby keeps the error a rescue raises over as the new error's cause,** and prints it after the message. A refused token gets one message for every cause and no `cause` behind it, so nothing tells one failure from another.

They are in `lib/proof`, not the domain gem, because making a key and a nonce draws random numbers inside OpenSSL, and the domain never draws a random number itself. They need no port, because nothing in the domain calls them.

Options weighed:

- X25519 for the runner's key: Ruby's `openssl` has it, but the server's key is P-256, and with one curve Proof has one kind of key.
- A nonce of zeros, since each token has a separate key: it is safe, and a random nonce costs nothing and leaves no reader wondering.
- The two public keys as associated data instead of in the key derivation: either binds them, and HKDF's info is where RFC 5869 puts what a key is for.

## The server's key and certificate

`Proof::Server::IdentityFiles` keeps the key as `key.pem`, which only the server's account can read, and a certificate for it as `certificate.pem`, in the server's folder ([Where the server keeps its state](architecture.md#where-the-server-keeps-its-state)). On the server's first start neither file is there, and it makes both. On every start after that it reads them. Every computer and runner that trusts the server knows it by its key, and refuses a server with any other key ([How Proof works](../../how-proof-works.md#trust-and-tokens)), so the server never replaces a key:

- It makes a key only when neither file is there. It refuses a certificate whose key is missing, and the message says to put the key back, or to delete both files and have every computer and runner trust the server again.
- It writes each file under a temporary name, syncs it to the disk, and then links it to its name. Making a link fails when the name is taken, where a rename replaces the file, so two servers that start at once can't each write a key, and a crash can't leave a key file with no key in it. A server whose link fails because the other server's file got there first reads that file and goes on, so both start with one key and one certificate.
- The certificate is the only file the server makes again: when only the key is there, it makes a certificate for the key, and the fingerprint stays the same.

The certificate is self-signed, with the extensions of a TLS server that is no certificate authority. Its validity has no end: its `notAfter` is 9999-12-31 23:59:59 UTC, which [RFC 5280, section 4.1.2.5](https://www.rfc-editor.org/rfc/rfc5280#section-4.1.2.5), gives a certificate with no well-defined expiration date. The command, the runners, and Git trust the pin, never the certificate's dates, so an end would only make OpenSSL refuse a key they trust. It holds no host name, because the server's address is whatever name the command and the runners reach it by. `Proof::Server::Identity` holds the key and the certificate together: the server's identity, as Apple's Security framework calls a certificate with its private key.

Options weighed:

- A new certificate for the key on every start: the pin would stay the same, but a client that keeps the certificate itself, as Git does with `http.sslCAInfo`, would refuse the next one.
- A certificate that ends after a year, as a public certificate authority's does: nothing trusts the dates, and the server would have to renew it for no gain.
- A key made again when its file is damaged or missing: every computer and runner would refuse the server, and nothing on the server would say why.
- Writing each file with a rename: a second server that starts at the same moment would replace the first one's key.
- The `localhost` gem: it puts an IP address in a DNS-name field, adds a separate certificate authority, and writes under `~/.local/state`. Falcon's TLS setup loads only RSA keys.
