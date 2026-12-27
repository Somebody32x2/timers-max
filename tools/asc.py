#!/usr/bin/env python3
"""App Store Connect API helper for tools/testflight.sh (Mac; reads ~/.config/liftant-build/env and its .p8 key).

  asc.py get PATH                               print a GET response as JSON
  asc.py profiles TAG GROUP BUNDLE_ID...        make sure an active App Store profile "TAG AppStore <id>" granting
                                                App Group GROUP ("" for none) exists for each ID (Apple Distribution
                                                certificate) and install it for Xcode
  asc.py wait-build BUNDLE_ID VERSION BUILD     wait until App Store Connect has processed the build
  asc.py internal-group BUNDLE_ID GROUP EMAIL…  internal TestFlight group with access to all builds; adds the testers
                                                (App Store Connect users) to it. Never creates an external group.
"""
import base64, json, os, plistlib, subprocess, sys, time, urllib.error, urllib.parse, urllib.request

CONFIG = os.path.expanduser('~/.config/liftant-build')
env = {}
for line in open(os.path.join(CONFIG, 'env')):
    line = line.strip()
    if '=' in line and not line.startswith('#'):
        k, v = line.split('=', 1)
        env[k.removeprefix('export ').strip()] = v.strip().strip('"\'').replace('$HOME', os.path.expanduser('~'))
KEY_ID = env.get('ASC_KEY_ID') or env['KEY_ID']
ISSUER_ID = env.get('ASC_ISSUER_ID') or env['ISSUER_ID']
KEY_PATH = env.get('ASC_KEY_PATH') or os.path.join(CONFIG, f'AuthKey_{KEY_ID}.p8')


def _b64(x):
    return base64.urlsafe_b64encode(x).rstrip(b'=')


def token():
    head = _b64(json.dumps({"alg": "ES256", "kid": KEY_ID, "typ": "JWT"}).encode())
    now = int(time.time())
    body = _b64(json.dumps({"iss": ISSUER_ID, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}).encode())
    msg = head + b'.' + body
    der = subprocess.run(['openssl', 'dgst', '-sha256', '-sign', KEY_PATH], input=msg,
                         capture_output=True, check=True).stdout
    i = 2 + (der[1] & 0x7f if der[1] & 0x80 else 0)  # DER ECDSA signature -> raw r||s

    def integer(i):
        n = der[i + 1]
        return der[i + 2:i + 2 + n].lstrip(b'\0').rjust(32, b'\0'), i + 2 + n
    r, i = integer(i)
    s, _ = integer(i)
    return (msg + b'.' + _b64(r + s)).decode()


def call(method, path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request('https://api.appstoreconnect.apple.com' + path, data=data, method=method,
                                 headers={'Authorization': 'Bearer ' + token(), 'Content-Type': 'application/json'})
    try:
        with urllib.request.urlopen(req, timeout=60) as f:
            raw = f.read()
            return f.status, (json.loads(raw) if raw else {})
    except urllib.error.HTTPError as e:
        raw = e.read()
        return e.code, (json.loads(raw) if raw else {})


def ok(method, path, body=None):
    status, j = call(method, path, body)
    if status >= 300:
        sys.exit(f"asc.py: {method} {path}: {status} {[e.get('detail') for e in j.get('errors', [])]}")
    return j


def q(**params):
    return '?' + urllib.parse.urlencode(params)


def bundle_resource(identifier):
    for d in ok('GET', '/v1/bundleIds' + q(**{'filter[identifier]': identifier, 'limit': 200}))['data']:
        if d['attributes']['identifier'] == identifier:
            return d['id']
    sys.exit(f'asc.py: bundle ID {identifier} is not registered')


def app_resource(bundle_id):
    apps = ok('GET', '/v1/apps' + q(**{'filter[bundleId]': bundle_id}))['data']
    if not apps:
        sys.exit(f'asc.py: no App Store Connect app record for {bundle_id}')
    return apps[0]['id']


def profile_entitlements(content):
    # `security cms -D` needs an unlocked keychain (not over SSH); openssl only unwraps the signed data.
    decoded = subprocess.run(['openssl', 'smime', '-inform', 'der', '-verify', '-noverify'], input=content,
                             capture_output=True, check=True).stdout
    return plistlib.loads(decoded).get('Entitlements', {})


def profiles(tag, group, ids):
    certs = [c for c in ok('GET', '/v1/certificates' + q(**{'filter[certificateType]': 'DISTRIBUTION'}))['data']]
    if not certs:
        sys.exit('asc.py: no Apple Distribution certificate on the team')
    cert = max(certs, key=lambda c: c['attributes']['expirationDate'])['id']
    dirs = [os.path.expanduser('~/Library/Developer/Xcode/UserData/Provisioning Profiles'),
            os.path.expanduser('~/Library/MobileDevice/Provisioning Profiles')]
    for identifier in ids:
        name = f'{tag} AppStore {identifier}'
        existing = ok('GET', '/v1/profiles' + q(**{'filter[name]': name, 'fields[profiles]':
                                                    'name,profileState,profileContent,uuid'}))['data']
        existing = [p for p in existing if p['attributes']['name'] == name]  # the filter also matches longer names
        # A profile made before the App Group was assigned to the App ID lacks it: replace it.
        profile = next((p for p in existing if p['attributes']['profileState'] == 'ACTIVE' and (not group or group in
                        profile_entitlements(base64.b64decode(p['attributes']['profileContent']))
                        .get('com.apple.security.application-groups', []))), None)
        for stale in existing:
            if stale is not profile:
                call('DELETE', f"/v1/profiles/{stale['id']}")
                for d in dirs:
                    path = os.path.join(d, f"{stale['attributes']['uuid']}.mobileprovision")
                    if os.path.exists(path):
                        os.remove(path)
        if profile is None:
            profile = ok('POST', '/v1/profiles', {'data': {
                'type': 'profiles', 'attributes': {'name': name, 'profileType': 'IOS_APP_STORE'},
                'relationships': {'bundleId': {'data': {'type': 'bundleIds', 'id': bundle_resource(identifier)}},
                                  'certificates': {'data': [{'type': 'certificates', 'id': cert}]}}}})['data']
            print(f'created profile {name}')
        attrs = profile['attributes']
        content = base64.b64decode(attrs['profileContent'])
        groups = profile_entitlements(content).get('com.apple.security.application-groups', [])
        if group and group not in groups:
            sys.exit(f'asc.py: {name} grants app groups {groups}, not {group}: assign {group} to the App ID '
                     f'{identifier} (developer.apple.com › Identifiers), then rerun')
        for d in dirs:
            os.makedirs(d, exist_ok=True)
            with open(os.path.join(d, f"{attrs['uuid']}.mobileprovision"), 'wb') as f:
                f.write(content)
        print(f"installed {name} ({attrs['uuid']}); app groups {groups}")


def wait_build(bundle_id, version, build, timeout=3600):
    app = app_resource(bundle_id)
    deadline = time.time() + timeout
    while True:
        builds = ok('GET', '/v1/builds' + q(**{'filter[app]': app, 'filter[version]': build,
                                               'filter[preReleaseVersion.version]': version}))['data']
        state = builds[0]['attributes']['processingState'] if builds else 'NOT_YET_VISIBLE'
        print(f'{time.strftime("%H:%M:%S")} build {version} ({build}): {state}', flush=True)
        if state == 'VALID':
            return builds[0]['id']
        if state in ('FAILED', 'INVALID'):
            sys.exit(f'asc.py: build {build} processing {state}')
        if time.time() > deadline:
            sys.exit(f'asc.py: build {build} not processed after {timeout} s')
        time.sleep(30)


def internal_group(bundle_id, group_name, emails):
    app = app_resource(bundle_id)
    groups = ok('GET', f'/v1/apps/{app}/betaGroups' + q(limit=200))['data']
    group = next((g for g in groups if g['attributes']['name'] == group_name), None)
    if group is None:
        group = ok('POST', '/v1/betaGroups', {'data': {
            'type': 'betaGroups', 'attributes': {'name': group_name, 'isInternalGroup': True, 'hasAccessToAllBuilds': True},
            'relationships': {'app': {'data': {'type': 'apps', 'id': app}}}}})['data']
        print(f'created internal group {group_name}')
    if not group['attributes'].get('isInternalGroup'):
        sys.exit(f'asc.py: group {group_name} exists and is external; refusing to use it')
    gid = group['id']
    members = {t['attributes'].get('email', '').lower()
               for t in ok('GET', f'/v1/betaGroups/{gid}/betaTesters' + q(limit=200))['data']}
    for email in emails:
        if email.lower() in members:
            print(f'{email} already in {group_name}')
            continue
        status, j = call('POST', '/v1/betaTesters', {'data': {
            'type': 'betaTesters', 'attributes': {'email': email},
            'relationships': {'betaGroups': {'data': [{'type': 'betaGroups', 'id': gid}]}}}})
        if status >= 300:
            sys.exit(f"asc.py: adding {email}: {status} {[e.get('detail') for e in j.get('errors', [])]}")
        print(f'added {email} to {group_name}')
    builds = ok('GET', f'/v1/betaGroups/{gid}/builds' + q(limit=200))['data']
    print(f"{group_name}: internal, all builds {group['attributes'].get('hasAccessToAllBuilds')}, "
          f"{len(builds)} build(s) {[b['attributes']['version'] for b in builds]}")


if __name__ == '__main__':
    cmd, args = (sys.argv[1], sys.argv[2:]) if len(sys.argv) > 1 else ('-h', [])
    if cmd == 'get' and len(args) == 1:
        status, j = call('GET', args[0])
        print(json.dumps({'status': status, **j}, indent=1))
    elif cmd == 'profiles' and len(args) >= 3:
        profiles(args[0], args[1], args[2:])
    elif cmd == 'wait-build' and len(args) == 3:
        wait_build(*args)
    elif cmd == 'internal-group' and len(args) >= 3:
        internal_group(args[0], args[1], args[2:])
    else:
        sys.exit(__doc__)
