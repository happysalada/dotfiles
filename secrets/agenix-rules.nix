# agenix access-control list: maps each encrypted file under secrets/ to the
# public keys allowed to decrypt it.
#
# Reset 2026-08-22: every previous secret was stale and got deleted along with
# its .age file. The old recipient lists remain in git history.
#
# NOTE: deleting the .age files did NOT revoke anything. The old ciphertext is
# still in git history and still decryptable by any of the keys below, so the
# credentials themselves have to be rotated at each provider (Cloudflare,
# OpenAI/Anthropic, R2/S3, restic, Vaultwarden, SurrealDB, ...).
#
# To add a secret back:
#   1. add an entry here, e.g.  "openai.key.age".publicKeys = [ yt_at_strix ];
#   2. agenix -e openai.key.age
#   3. declare it in the consuming module as age.secrets.<NAME>.file
#
# Run agenix from this directory so it discovers agenix-rules.nix. After
# changing any recipient list, run `agenix -r` from a machine that already
# holds one of the existing keys. Once the secrets are encrypted to the age
# recipient below, editing or decrypting one needs `-i ~/.ssh/id_ed25519_pq`:
# the CLI only auto-discovers ~/.ssh/id_ed25519 and id_rsa.
let
  yt = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGyQSeQ0CV/qhZPre37+Nd0E9eW+soGs+up6a/bwggoP";
  bee = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAfjnEV/TFBBTdXTvkSGMyZeACljsb6HfXMuRUZro3QO";
  yt_at_bee = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIN6izq2YuBOyFAhNmvyKtxH1vUlwiw0LbeopmmsodfDC yt@bee";
  # yt's key on strix: a post-quantum age recipient (ML-KEM-768 + X25519), not
  # an SSH key. The identity is ~/.ssh/id_ed25519_pq.
  yt_at_strix = "age1pq17dung6wscgjcqd2ymfm5sxvvaspy3822ptdvhqqf2x706247kydf3qh929hwhddqpg34aagmkaz8dxaycyr6p067qq0a9sm70pm8t4pz4anlwl543fqmtz909k9csrygshrzx6ypzhxxke6rjqzs9s3rsj5fvzru4da5d2pyyx6qq0rk9c27nykxdzh45uuxvl4qq04eyac40sknuwr3gtruzss33kwfh8djxsdgws5r48qwtvr3ml9ygnarqxm46qg5pz908urrsx36qz98yyujlyzg7yu3c243fqmjgd3zx2g469857uznsc6tcwq2qfwdq42nzg972k4780fzre9zewknyr4c0j30etq4usxyzd848kel0znhqerkf639qq9tmnxjjk0gc29raxv3xcgtggjj5f22decgzv8ye2k0u5g9uqnj4cnzz9wyyy75kaptv4y6en2c4yymknqyvnj3sze598yp62kzuccmhj5lxuz9jgnxhdyhnzr9ua8x5clkyqzksqyq3qvfanp4ywqnh8q0dzpfmd4tfgzudgtn7tg4469c4nxa3d4gdsgnpxst4rct29ptww844sml246ezyd9k2r3wedy5vawqgxf2z4rshasl05upx92jsntwwjf7s6eecnench4yazlygzesqla3wy79d45zll2gvuhenmh2ycqndv70w24hv0sd2sdqganz59g45z6gknsdqzsjk0tzncahx9xtkalrfn6t3lsx6ersppm9gyk2qd3965p5gkxds2p3nyx6hp9jxyexeaq35222jj609dj0wat5uyy8vf32n3j5058pz85ryks6pykg3v4kx3svet8h37tjf8rlcm7ga9x4m2nwz3lrgcgxxry5wv306jnu2g6pp8fggj6qzq0265n8tp5m208zenvquxyfvnnqy2uzvnk8dejtlwezdvtxqzadvap0wc55ue6z66hw7cxpd0cmkn973gjlf8jvwqcjcau9j59xq2h0h2x4jyccn9vn8ur8gwqlhqq48mplzv3chwmpn575uz4sgn4w5cmv5m2r0tnq775x3fq3j2uptc5ek0r3ktjn253qm92hs3pcyjre84ty4rpf8u480phkendxpquurnx8z7xhxssdsg9hckdu6s3u5sexcu0qcwtn349tznhn9ysj6c2gmc4xkej8f3247epk3gxr9mxw6xffvu0hzqe6hq8q3362h8fhprskep38q4yn5rm4fd5epzr2763gzyypz8nh3vz7s9gxqcf984hf9yjx33nv8xwz9g9kcsh2x2evml8vpsrp6ztv7vxz86kqtz8w9crtgluzwqrts9f0let55k9cygadd56nk9nzkcv45nufwtdrpq8wqg8lunvurmpmlcc90nfyemzkvm5xkjfdm3y3zr38rhpyh080ysnr6kftmn48j9tpvs2prlc576zv9anj599emdupntl5f03vqj9w2pvtqap29tz9g8uq7fty6kyvsvrv4924fqjw2yqxyn8qp7venq7m5mxca6ren4f09fm3dcg4tzuqdeep0fht7qv0pe6aqxlh4s7jz2qaxvqf2nnq3fzty286vfp9aj6l26sryl0swqehv7vdcg9frpfgshec5xq2u59js4kmepgajxp6xtqcqrthgyth2qprjj7tp55gc08grn7kuadkgv4ccjdsttrz974pzcsg5ltwz9fmutcc33kdhdznftwgwx8g6c3sdage0zmunftr4lqs6gzjv3kn3e3fmuzhzt6z06eq76eywrpz56eyuf2vwvttnx6ddn9vgpyw92smas63neec89dwgsw56zlcz7fmpwys3fklhvczq3uw20xpxvteyt0fdjqd9xdhv0zqd4t9sg5g3lh37eteq720ymfeqyqzlvjh7zfh35zsl7fshlc37zge405yy0mndxh";
  hetz = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIByQBosyis0iJG5F4Dt72DOR9xtlL4wM/q1lbMA6cu+F root@hetzner-AX41-UEFI-ZFS-NVME";
in
# Unused keys stay here so adding a recipient remains a one-line change.
{
  "deepseek.api.key.age".publicKeys = [ yt_at_strix ];

  # A fine-grained, read-only GitHub PAT, read as `$env.GH_TOKEN` by the agent
  # entry points at launch (declared in homes/programs/gh.nix, read by nono.nix
  # and machines/strix/reasonix.nu). strix only for now: it is the machine with a
  # keyring login to fall back on, and bee/hetz read nothing from it yet - this
  # list grows only when a server needs the token itself. The ciphertext is
  # created with an empty plaintext and stays empty until a token is pasted in;
  # gh reads an empty GH_TOKEN as unset and keeps using the keyring login.
  "github.token.age".publicKeys = [ yt_at_strix ];

  # rustic offsite backups: the repository password (the encryption key for the
  # whole repo - losing it loses the backups) and the B2 application key, which
  # also carries the bucket id. strix only for now.
  "rustic.password.age".publicKeys = [ yt_at_strix ];
  "b2.credentials.age".publicKeys = [ yt_at_strix ];
  "b2-comics.credentials.age".publicKeys = [ yt_at_strix ];

  # Password of the retired local rustic repository on the second drive, still
  # needed to read it until that repository is deleted. Losing it makes the
  # repository unreadable, so keep the off-machine copy until then.
  "rustic-local.password.age".publicKeys = [ yt_at_strix ];

  # Meilisearch master key (modules/meilisearch.nix). strix only for now, same
  # as the two above - grow the list when bee's instance is revived.
  "meilisearch.master-key.age".publicKeys = [ yt_at_strix ];

  # fundies API keys, read as systemd credentials by services.fundies. strix
  # only: the pipelines run there. Empty until a key is pasted with
  # `agenix -e <file>` from secrets/.
  "edinet.api.key.age".publicKeys = [ yt_at_strix ];
  "dart.api.key.age".publicKeys = [ yt_at_strix ];
  "openpermid.api.key.age".publicKeys = [ yt_at_strix ];
  "openfigi.api.key.age".publicKeys = [ yt_at_strix ];

  # financialfilings.com filings API key, in the same shape as the four above:
  # a raw key for LoadCredential, no service reads it yet. strix only.
  "financialfilings.api.key.age".publicKeys = [ yt_at_strix ];

  # OpenPanel's COOKIE_SECRET, AUTH_SECRET and ENCRYPTION_KEY as an env file
  # (modules/openpanel-local.nix). Losing the ENCRYPTION_KEY loses the stored
  # integration credentials. strix only.
  "openpanel.env.age".publicKeys = [ yt_at_strix ];

  # URLHaus Auth-Key from auth.abuse.ch. Every URLHaus export now sits behind
  # one, on urlhaus-api.abuse.ch, so a fetcher for its ClamAV signature file
  # would read this. fangfrisch cannot: it sends no auth header and still
  # points at the retired /downloads/ path. strix only for now.
  "urlhaus.api.key.age".publicKeys = [ yt_at_strix ];

  # The credentials JSON from `cloudflared tunnel create fundies`, read by
  # services.cloudflared in modules/fundies-tunnel.nix. It carries the tunnel
  # secret, not an API token, so it belongs to this machine's agenix identity.
  "cloudflare-tunnel-fundies.age".publicKeys = [ yt_at_strix ];

  # CLOUDFLARE_ZONE_ID and CLOUDFLARE_PURGE_TOKEN as an env file, the token limited to purging
  # the fundies.io cache; read by the purge job enabled in modules/fundies-tunnel.nix.
  "cloudflare-purge.env.age".publicKeys = [ yt_at_strix ];

  # S3 credentials for the Cloudflare R2 bucket fundies-store (modules/fundies-r2.nix), as
  # an env file with the standard AWS names so every S3 client can read it. strix only.
  "r2.credentials.age".publicKeys = [ yt_at_strix ];
}
