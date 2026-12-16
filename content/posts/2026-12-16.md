+++
title = "Post-Quantum Hardening for SSH, Git, and Nix Home Manager"
date = 2026-12-16
+++


Most post-quantum cryptography (PQC) guides start by telling you to regenerate every key you own. For a working developer workstation, homelab bastion, and Git workflow, that advice is backwards. It confuses two different threat models, pushes you into fragmented PGP tooling, and misses the easiest real-world leaks.

This post walks through a practical, end-to-end post-quantum hardening pass across OpenSSH, Cloudflare Tunnel, Git commit signing, and Nix Home Manager, including the production gotchas that only show up when you actually wire it up.

## 1. Threat Model First: Key Exchange Now, Signatures Later

Quantum computers running Shor's algorithm break classical RSA, DSA, and elliptic-curve primitives (including Ed25519 and X25519). Symmetric ciphers like AES-256 and hashes like SHA-256/512 remain safe against Grover's algorithm (\~128-bit post-quantum security).

The operational distinction that matters today is confidentiality versus authentication:

* Key exchange (confidentiality) is urgent now because of harvest-now, decrypt-later (HNDL). Any encrypted SSH session, TLS stream, or encrypted secrets file captured today can be decrypted once a cryptographically relevant quantum computer exists.
* Digital signatures (authentication) have no HNDL equivalent. Breaking an Ed25519 SSH login key years from now does not decrypt past sessions; an attacker needs a working quantum computer live during the handshake to impersonate you.

That single distinction sets the priority order: enforce hybrid post-quantum key exchange everywhere first, encrypt secrets at rest with post-quantum recipients second, and rotate authentication/signing keys as servers and Git forges actually support them.

## 2. Why We Dropped GPG for SSH, Git, and X.509

Many engineers still try to anchor SSH, Git signing, and certificates under one GPG/OpenPGP identity. In 2026, that creates more friction and worse post-quantum coverage than using native tools.

The OpenPGP ecosystem itself has split into incompatible camps:

* OpenPGP v4 ([RFC 4880](https://www.pgp.net/guides/openpgp-standards)) remains the universal baseline, but relies on SHA-1 fingerprints and has no post-quantum signing.
* OpenPGP v6 ([RFC 9580](https://en.wikipedia.org/wiki/OpenPGP) + [RFC 9980](https://pqprobe.com/blog/ai-cryptography-rumors-developer-workstation)) is the current IETF standard with SHA-256 fingerprints, AEAD, Argon2, hybrid ML-KEM encryption, and hybrid ML-DSA / standalone SLH-DSA signing (implemented by Sequoia and rPGP).
* LibrePGP v5 (backed by [GnuPG 2.5](https://en.wikipedia.org/wiki/GNU_Privacy_Guard)) forked from an earlier draft, implements its own incompatible Kyber/ML-KEM encryption format, and still has no post-quantum signing algorithm.

Here is how the variants compare specifically for Git and SSH workflows:


| Variant / Tool             | Spec &amp; Key Version          | Post-Quantum Coverage                                    | Git Commit Signing                                        | SSH Auth Support                          |
| -------------------------- | ------------------------------- | -------------------------------------------------------- | --------------------------------------------------------- | ----------------------------------------- |
| OpenPGP v4                 | RFC 4880 + 6637 (v4)            | Encryption subkey only (RFC 9980 ML-KEM-768+X25519)      | Universal (GitHub &amp; GitLab show Verified)             | Classical only via `gpg-agent`            |
| GnuPG 2.5                  | LibrePGP v5 (non-IETF)          | Hybrid ML-KEM encryption only; no PQ signing             | Native default, but forges accept v4 classical only       | Classical only via `gpg-agent`            |
| Sequoia (`sq` 1.4+) / rPGP | IETF RFC 9580 (v6) + RFC 9980   | Full PQC: ML-KEM (enc) + ML-DSA / SLH-DSA (sign)         | Local/CI via `sq-git`; GitHub &amp; GitLab reject v6 keys | Classical only via `gpg-sq` + `gpg-agent` |
| Native OpenSSH 10.6+       | Native SSH (`gpg.format = ssh`) | `mlkem768x25519-sha256` KEX + `ssh-mldsa44-ed25519` keys | Native; forges accept Ed25519 today (not ML-DSA yet)      | Full PQ KEX + PQ host/user/CA auth        |


Two architectural conclusions follow:

* No PGP variant gives you post-quantum SSH authentication because `gpg-agent` does not support OpenSSH's `ssh-mldsa44-ed25519`.
* Never convert between OpenPGP and X.509 (or reuse private keys across SSH, Git, TLS, and Android APK signing). Conversions lose all metadata and trust chains, break completely on PQC composites, and widen blast radius.

Split cleanly by protocol: native OpenSSH for SSH and Git, native X.509 (OpenSSL 3.5+ for private CA/TLS, JDK 24 `keytool` + Android Build-Tools 37 `apksigner` for [APK Signature Scheme v3.2](https://source.android.com/docs/security/features/apksigning/v3-2) hybrid ML-DSA-65/87 signing), and `age` + `sops-nix` for secrets at rest.

## 3. Enforcing Strict PQ Key Exchange Across Multi-Hop SSH and Cloudflare Tunnel

Consider a common homelab access path:

```sh
ssh -J user@bastion.example.com root@10.0.0.10
```

where `bastion.example.com` is a Dockerized OpenSSH jump host behind `cloudflared`. That path has three distinct cryptographic legs, and all three need to fail closed against classical fallback.

### Leg 1: Cloudflare Tunnel (`cloudflared`)

By default, `cloudflared` runs in `PostQuantumPrefer` mode, advertising `[X25519MLKEM768, P256Kyber768Draft00, CurveP256]` and allowing silent downgrade to classical P-256 or HTTP/2 if UDP is blocked ([cloudflared crypto package](https://pkg.go.dev/github.com/cloudflare/cloudflared/crypto)).

Setting `TUNNEL_POST_QUANTUM=true` (or `--post-quantum` in the CLI command) switches `cloudflared` to `PostQuantumStrict` and drops `CurveP256`:

```yaml
services:
  cloudflared:
    image: erisamoe/cloudflared
    command: tunnel run
    environment:
      - TUNNEL_TOKEN
      - TUNNEL_POST_QUANTUM=true
```

Verify in container logs that `CurveP256` disappears from `Tunnel connection curve preferences`:

```sh
docker logs bastion_cloudflared 2>&1 | grep -i "curve preferences"
# Expected: [X25519MLKEM768 CurveID(65074)]
```

### Legs 2 and 3: Subtract Classical KEX Instead of Pinning

Avoid hardcoding `KexAlgorithms mlkem768x25519-sha256` on servers or clients. Pinning freezes your config to one algorithm and blocks automatic upgrades when future OpenSSH releases ship stronger defaults.

Instead, use OpenSSH's leading `-` subtraction syntax with wildcards in a `00-pqc.conf` drop-in (OpenSSH uses first-match-wins, so `00-` overrides later distro defaults):

```sshconfig
# /etc/ssh/sshd_config.d/00-pqc.conf
KexAlgorithms -curve25519-*,ecdh-sha2-*,diffie-hellman-*
```

Always inspect the effective runtime configuration with `sshd -T` before reloading, and keep a second SSH session open:

```sh
sudo sshd -t && sudo sshd -T | grep -i '^kexalgorithms'
# Expected: kexalgorithms mlkem768x25519-sha256,sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com
```

Three real-world gotchas to watch for:

* Minimal distros (such as Alpine with OpenRC) may ship `/etc/ssh/sshd_config` without an `Include /etc/ssh/sshd_config.d/*.conf` line. If `sshd -T` still prints `curve25519-sha256`, prepend `Include /etc/ssh/sshd_config.d/*.conf` to `/etc/ssh/sshd_config` and reload (`rc-service sshd reload`).
* `docker compose up -d` does not restart a container when you only modify files inside a bind mount; run `docker compose up -d --force-recreate` (or `docker compose restart bastion`) and re-verify.
* Do not rush to build a custom `alpine:edge` OpenSSH 10.6p2 bastion image just for `ssh-mldsa44-ed25519` auth keys unless you are ready to own rolling security rebuilds (such as [CVE-2026-123158](https://alpinelinux.org/posts/2026-11-05-openssh-password-authentication-bypass/)) and upgrade every target host and client to 10.6p2+ as well. An Ubuntu-based bastion on OpenSSH 10.2p1 already gives you `mlkem768x25519-sha256` HNDL protection with zero custom image maintenance.

Verify both hops end to end from your client:

```sh
ssh -v -J user@bastion.example.com root@10.0.0.10 exit 2>&1 | grep "kex: algorithm"
# Expect mlkem768x25519-sha256 printed twice (once per hop)
```

### Bonus Win on Git Remotes

The same `-curve25519-*,ecdh-sha2-*,diffie-hellman-*` rule works cleanly across mixed Git forges:

* `github.com` negotiates `mlkem768x25519-sha256`.
* Older GitHub Enterprise Server instances (pre-3.24) negotiate `sntrup761x25519-sha512` today and automatically upgrade to `mlkem768x25519-sha256` the day the server upgrades, with zero client config changes.

## 4. Native Git SSH Signing in Nix Home Manager

With `gpg.format = ssh`, Git uses `ssh-keygen` directly for commit and tag signing, and both GitHub and GitLab display Verified badges without GPG installed:

```nix
let
  sshPubKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAA... alice@example.com";
in
{
  programs.git = {
    enable = true;
    signing = {
      format = "ssh";
      key = "${config.home.homeDirectory}/.ssh/id_ed25519";
      signByDefault = true;
    };
    settings = {
      tag.gpgSign = true;
      gpg.ssh.allowedSignersFile = "${config.home.homeDirectory}/.ssh/allowed_signers";
    };
  };

  home.file.".ssh/id_ed25519.pub".text = "${sshPubKey}
";
  home.file.".ssh/allowed_signers".text = ''
    alice@example.com,alice@corp.example.com namespaces="git" ${sshPubKey}
  '';
}
```

Point `programs.git.signing.key` at the private key path (`~/.ssh/id_ed25519`) rather than `.pub`. When given a `.pub` file, `ssh-keygen -Y sign` expects the private key to already be loaded in `ssh-agent` and fails with `No private key found` if the agent is empty after a reboot.

## 5. The Nix Secrets Footgun: Plaintext `secrets.nix` + Public Cachix

While moving SSH keys into Home Manager, we uncovered a classic Nix security trap: importing a local `secrets.nix` and interpolating API tokens into `home.sessionVariables`, `.bash_profile`, or `programs.fish.interactiveShellInit`.

Anything evaluated by Nix is written into `/nix/store` with `0444` world-readable permissions. Worse, if you run `cachix watch-store <cache>` on your workstation against a public Cachix cache (easily checked via `curl -sI https://<cache>.cachix.org/nix-cache-info` returning `HTTP/2 200`), every generated dotfile and flake source containing those tokens is automatically uploaded to the public internet.

Never put plaintext secrets in Nix evaluation, and never run `cachix watch-store` against a public cache on a workstation.

### The Fix: `sops-nix` with Post-Quantum `age` Keys

[sops-nix](https://github.com/Mic92/sops-nix) embeds SOPS 3.13+ and natively supports hybrid post-quantum `age` keys (`age1pq1...`, ML-KEM-768 + X25519, per [age 1.3/1.4](https://dev.to/devopsdaily/age-14-went-post-quantum-moving-sops-secrets-to-ml-kem-keys-and-why-updatekeys-is-not-enough-1gbj)). Only PQ-encrypted ciphertext ever enters Git or `/nix/store`; at Home Manager activation time, `sops-nix` decrypts secrets directly to `0400`/`0600` files outside `/nix/store`.

1. Generate one out-of-band PQ master key (never commit it; back it up to your password manager):

```sh
mkdir -p ~/.config/sops/age && chmod 700 ~/.config/sops/age
nix shell nixpkgs#age -c sh -c '
  umask 077
  age-keygen -pq -o ~/.config/sops/age/keys.txt 2>/dev/null || age-keygen -o ~/.config/sops/age/keys.txt
  age-keygen -y ~/.config/sops/age/keys.txt
'
```

2. Point `.sops.yaml` at your `age1pq1...` recipient and wire `sops-nix` into `common.nix`:

```nix
  sops = {
    age.keyFile = "${config.home.homeDirectory}/.config/sops/age/keys.txt";
    defaultSopsFile = ./secrets.enc.yaml;
    secrets.ssh_private_key = {
      path = "${config.home.homeDirectory}/.ssh/id_ed25519";
      mode = "0600";
    };
  };
```

3. Load API tokens at shell runtime from decrypted paths instead of interpolating them into Nix strings:

```nix
  sops.secrets.hf_token.mode = "0400";

  # In .bash_profile / .zshenv:
  # [ -r "${config.sops.secrets.hf_token.path}" ] && export HF_TOKEN="$(cat "${config.sops.secrets.hf_token.path}")"

  # In programs.fish.interactiveShellInit:
  # if test -r "${config.sops.secrets.hf_token.path}"
  #   set -gx HF_TOKEN (string trim < "${config.sops.secrets.hf_token.path}")
  # end
```

### Two Sharp Edges to Avoid with `sops-nix`

* macOS `sops` CLI path mismatch: `sops-nix` honors `sops.age.keyFile`, but the standalone `sops` CLI on macOS defaults to `~/Library/Application Support/sops/age/keys.txt`. Export `SOPS_AGE_KEY_FILE = "${config.home.homeDirectory}/.config/sops/age/keys.txt";` in `home.sessionVariables` so CLI commands work uniformly across macOS and Linux.
* The YAML `|-` trailing-newline trap: if you populate `ssh_private_key` using shell command substitution (`$(cat ~/.ssh/id_ed25519)`), POSIX shells strip the final newline, producing `ssh_private_key: |-`. OpenSSH rejects private keys missing a trailing ` ` with `Error loading key ...: invalid format`. Edit the file with `sops` and change `ssh_private_key: |-` to `ssh_private_key: |` so YAML preserves the final newline.

## Rollout Checklist

* Enforce PQ-only KEX via subtraction (`KexAlgorithms -curve25519-*,ecdh-sha2-*,diffie-hellman-*`) on clients, bastions, and target servers; verify with `sshd -T` and `ssh -v`.
* Set `TUNNEL_POST_QUANTUM=true` on every `cloudflared` instance and confirm `CurveP256` disappears from logs.
* Drop GPG for SSH/Git; use native OpenSSH (`gpg.format = ssh`) and wait for OpenSSH 10.6+ / forge support before rotating auth keys to `ssh-mldsa44-ed25519`.
* Audit your Nix config for plaintext secrets in `/nix/store` and disable `cachix watch-store` on workstations; migrate secrets and private SSH keys to `sops-nix` with `age1pq1...` recipients.

## Sources

* [OpenPGP standards: RFC 1991, 2440, 4880, 9580 and LibrePGP](https://www.pgp.net/guides/openpgp-standards)
* [mldsa44-ed25519: post-quantum SSH keys and what to do now](https://oxisoft.io/blog/post-quantum-ssh-keys-what-to-do-now/)
* [OpenSSH Security Configuration Guide (GoodTLS)](https://goodtls.com/openssh)
* [cloudflared crypto package documentation](https://pkg.go.dev/github.com/cloudflare/cloudflared/crypto)
* [age 1.4 Went Post-Quantum: Moving SOPS Secrets to ML-KEM Keys](https://dev.to/devopsdaily/age-14-went-post-quantum-moving-sops-secrets-to-ml-kem-keys-and-why-updatekeys-is-not-enough-1gbj)
* [Android APK Signature Scheme v3.2](https://source.android.com/docs/security/features/apksigning/v3-2)
