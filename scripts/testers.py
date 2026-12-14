#!/usr/bin/env python3
"""Makes sure an app has an internal TestFlight group that gets every build, with you in it.

Used by .github/workflows/testflight.yml after an upload, so a new app's first release already
reaches your phone. Safe to run again: it only adds what is missing.

  testers.py --bundle-id ID [--group NAME] [--dry-run]

The group (default "Sam", or TESTFLIGHT_GROUP) is internal and has access to all builds. Its
testers are the account holder of the App Store Connect team, plus any addresses in
TESTFLIGHT_TESTERS (comma separated). Internal testers must be users of the team. When another
internal group already gets every build and has those testers, nothing is created.

Best effort, like tminus.py: a failure prints a warning and exits 0, so a release never fails
because of testers. Email addresses are never printed in full: workflow logs can be public.

Env: KEY_ID / ISSUER_ID / KEY_PATH (App Store Connect API key),
     TESTFLIGHT_GROUP, TESTFLIGHT_TESTERS (optional).
"""

import argparse
import os
import sys
import urllib.parse

from tminus import ASC_URL, asc_token, describe, request, summary, warn


def mask(email):
    user, _, domain = (email or "?").partition("@")
    return f"{user[:1]}…@{domain}"


def ensure(args, asc):
    apps = asc("GET", "/v1/apps?" + urllib.parse.urlencode({"filter[bundleId]": args.bundle_id}))["data"]
    if not apps:
        raise RuntimeError(f"No App Store Connect app for {args.bundle_id}")
    app_id = apps[0]["id"]

    users = asc("GET", "/v1/users?limit=200")["data"]
    by_email = {u["attributes"]["username"].lower(): u["attributes"] for u in users}
    wanted = [e for e, u in by_email.items() if "ACCOUNT_HOLDER" in (u.get("roles") or [])]
    for extra in os.environ.get("TESTFLIGHT_TESTERS", "").split(","):
        extra = extra.strip().lower()
        if not extra or extra in wanted:
            continue
        if extra in by_email:
            wanted.append(extra)
        else:
            warn("Tester skipped", f"{mask(extra)} is not a user of the App Store Connect team")

    groups = asc("GET", f"/v1/apps/{app_id}/betaGroups?limit=200")["data"]

    # An app set up by hand may already have this under another name: leave it alone.
    for g in groups:
        a = g["attributes"]
        if g["attributes"]["name"] == args.group or not (a.get("isInternalGroup") and a.get("hasAccessToAllBuilds")):
            continue
        members = asc("GET", f"/v1/betaGroups/{g['id']}/betaTesters?limit=200")["data"]
        emails = {(t["attributes"].get("email") or "").lower() for t in members}
        if all(e in emails for e in wanted):
            # Some groups are named after an address.
            name = mask(a["name"]) if "@" in a["name"] else a["name"]
            summary(f'TestFlight group "{name}" already gets every build and has its {len(wanted)} tester(s).')
            return

    group = next((g for g in groups if g["attributes"]["name"] == args.group), None)
    if group and not group["attributes"].get("isInternalGroup"):
        raise RuntimeError(f'The group "{args.group}" exists but is an external group')

    if group is None:
        if args.dry_run:
            summary(f'Would create the internal TestFlight group "{args.group}" with {len(wanted)} tester(s).')
            return
        group = asc(
            "POST",
            "/v1/betaGroups",
            {
                "data": {
                    "type": "betaGroups",
                    "attributes": {"name": args.group, "isInternalGroup": True, "hasAccessToAllBuilds": True},
                    "relationships": {"app": {"data": {"type": "apps", "id": app_id}}},
                }
            },
        )["data"]
        print(f'Created the internal TestFlight group "{args.group}"')
    elif not group["attributes"].get("hasAccessToAllBuilds"):
        if args.dry_run:
            summary(f'Would give the group "{args.group}" access to all builds.')
        else:
            asc(
                "PATCH",
                f"/v1/betaGroups/{group['id']}",
                {"data": {"type": "betaGroups", "id": group["id"], "attributes": {"hasAccessToAllBuilds": True}}},
            )
            print(f'Gave the group "{args.group}" access to all builds')

    current = asc("GET", f"/v1/betaGroups/{group['id']}/betaTesters?limit=200")["data"]
    present = {(t["attributes"].get("email") or "").lower() for t in current}
    added = []
    for email in wanted:
        if email in present:
            continue
        if args.dry_run:
            added.append(email)
            continue
        # Apple keeps one tester record per app, and refuses (409) to put another app's in this group.
        query = urllib.parse.urlencode({"filter[email]": email, "filter[apps]": app_id})
        existing = asc("GET", f"/v1/betaTesters?{query}")["data"]
        if existing:
            asc(
                "POST",
                f"/v1/betaGroups/{group['id']}/relationships/betaTesters",
                {"data": [{"type": "betaTesters", "id": existing[0]["id"]}]},
            )
        else:
            user = by_email[email]
            asc(
                "POST",
                "/v1/betaTesters",
                {
                    "data": {
                        "type": "betaTesters",
                        "attributes": {
                            "email": email,
                            "firstName": user.get("firstName"),
                            "lastName": user.get("lastName"),
                        },
                        "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": group["id"]}]}},
                    }
                },
            )
        added.append(email)

    verb = "Would add" if args.dry_run else "Added"
    if added:
        summary(f'{verb} {", ".join(mask(e) for e in added)} to the TestFlight group "{args.group}".')
    else:
        summary(f'TestFlight group "{args.group}" already has its {len(wanted)} tester(s).')


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--bundle-id", required=True)
    parser.add_argument("--group", default=os.environ.get("TESTFLIGHT_GROUP") or "Sam")
    parser.add_argument("--dry-run", action="store_true", help="say what would change, change nothing")
    args = parser.parse_args()

    key_id = "".join(os.environ.get("KEY_ID", "").split())
    issuer_id = "".join(os.environ.get("ISSUER_ID", "").split())
    key_path = os.path.expanduser(os.environ.get("KEY_PATH", "").strip())
    if not (key_id and issuer_id and os.path.isfile(key_path)):
        print("No App Store Connect API key on this Mac (scripts/setup-signing.sh): testers left as they are.")
        return 0

    def asc(method, path, body=None):
        token = asc_token(key_id, issuer_id, key_path)
        return request(method, f"{ASC_URL}{path}", {"Authorization": f"Bearer {token}"}, body)

    try:
        ensure(args, asc)
    except Exception as err:  # never fail a release over testers
        warn("TestFlight testers not updated", describe(err))
    return 0


if __name__ == "__main__":
    sys.exit(main())
