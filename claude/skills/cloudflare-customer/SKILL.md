---
name: cloudflare-customer
description: How Ben's personal sites, DNS, and Workers run on Cloudflare, and how to keep that separate from his Cloudflare job. Use before any Cloudflare work in a personal project, like running wrangler or cf, writing Workers code, changing DNS, redirects, rules, or Access, debugging a site's headers, or using the Cloudflare plugin.
---

# Cloudflare, as a customer

## Keep the accounts apart

- Personal projects use my personal accounts and tokens, work uses the work account, and neither's credentials touch the other. Before any write, check which account you're signed in to (`wrangler whoami`, `cf`'s profile, or the plugin's `whoami`); if it's the wrong one for the repo, stop and tell me.
- In personal projects, work from Cloudflare's public docs and behavior, not anything learned from a work repo, tool, or conversation. The rules under Privacy in Claude Code in the global `CLAUDE.md` apply in both directions.

## Where config lives

- Zone and account config belongs to my private [benbalter/dns](https://github.com/benbalter/dns) OpenTofu repo, the same way repo settings belong to github-settings. Change it there, never through the API, the dashboard, or the Cloudflare plugin's `execute` tool. Reads are fine.
- Zone rules run after a Worker, so they can override what a site sets itself. When a header from a site's `_headers` isn't live, check the zone's rules in the dns repo before changing the site.
- Sites run on Workers and deploy from GitHub Actions, with each Worker's config and custom domains in that site's Wrangler config. Host new sites the same way.

## Building on it

- Before writing Workers code or running `wrangler` or `cf`, load the matching `cloudflare:*` skill, and check current docs rather than memory: the platform changes faster than training data. Use Wrangler where the project has a Wrangler config and `cf` otherwise.
- Check plan limits before designing around a feature. When you propose or deploy anything that needs a paid plan or bills by usage, give the expected monthly cost, what drives it, and whether it can be hard-capped.

## Keep a friction log

When a Cloudflare API, SDK, CLI, Terraform provider resource, or doc gets in the way (a wrong or missing doc, an error that doesn't say what to do, a token permission that can't be scoped, something only the dashboard can do), don't quietly work around it. Tell me in your summary and save it to that project's memory: the date, a minimal repro, expected versus actual, whether you verified it or inferred it, and any public issue that already covers it. Don't file an issue or contact support for me, and don't write my role into a commit or PR.
