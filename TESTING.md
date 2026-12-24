# Testing

See the [community cookbook documentation on testing](https://github.com/chef-cookbooks/community_cookbook_documentation/blob/main/TESTING.MD).

CI uses Test Kitchen with Vagrant on an Ubuntu runner. To run an Ubuntu 22.04 guest locally with the default `kitchen.yml`, use `kitchen test default-ubuntu-2204 --destroy=always`.

## CI timeouts

Each VM job gets twice the mean runtime of successful first-attempt integration jobs from the last five completed CI runs, rounded up to whole minutes. The clock starts when the job starts on a runner. It includes package installation, guest boot, testing, a possible retry and cleanup. Queue time is excluded.

If GitHub history is unavailable or contains fewer than 30 samples, CI uses a baseline of 320 seconds, giving an 11-minute default. Each guest has three minutes to boot. A boot timeout allows one fresh guest within the original job limit.

Set these GitHub Actions variables at repository level to adjust future runs.

| Variable | Effect |
| --- | --- |
| `LVM_CI_TIMEOUT_MULTIPLIER` | Positive multiplier for the mean runtime. Defaults to `2`. |
| `LVM_CI_TIMEOUT_MINUTES` | Fixed whole minutes from 1 to 360. Takes precedence over the multiplier. Unset it to resume automatic calculation. |
