#!/usr/bin/env python3
"""PTY regression coverage for guided host preparation. No host is changed."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory(prefix='hive-guided-') as temporary:
    base = Path(temporary)
    fixture = base / 'fixture.sh'
    fixture.write_text('''#!/usr/bin/env bash
set -Eeuo pipefail
HIVE_ROOT=$1; shift
source "$HIVE_ROOT/scripts/suite/controller.sh"
source "$HIVE_ROOT/scripts/suite/guided-setup.sh"
unset HIVE_SETUP_LOCAL
hive_die() { printf '%s\\n' "$*" >&2; exit 1; }
hive_setup_sudo() {
  printf '%s\\n' "$*" >> "$TEST_LOG"; touch "$TEST_READY"
  [[ ${TEST_FAIL_HELPER:-} != certificate ]]
}
bash() {
  case "$*" in
    *install-prerequisites.sh*--check*) [[ -f "$TEST_READY" ]];;
    *console-certificate.sh*check*) return 1;;
    *install-prerequisites.sh*--dry-run*)
      if [[ ${TEST_NOTHING_TO_CHANGE:-} == yes ]]; then printf 'Nothing to change on Example OS (amd64).\\n'
      else printf 'reviewed helper: %s\\n' "$*"; fi;;
    *)
      printf 'reviewed helper: %s\\n' "$*"
      if [[ "$*" == *hive.sh* ]]; then printf '%s\\n' "$*" >> "$TEST_LOG"; fi
      if [[ "$*" == *'magnus-agent install'* && ${TEST_FAIL_HELPER:-} == agent ]]; then return 42; fi
      if [[ "$*" == *'magnus-agent enroll'* && ${TEST_FAIL_HELPER:-} == enroll ]]; then return 42; fi
      if [[ "$*" == *'ardent setup'* && ${TEST_FAIL_HELPER:-} == ardent ]]; then return 42; fi;;
  esac
}
# The repository checkout under test is not a release tag; cases choose what the check finds.
hive_setup_release_verified() { [[ ${TEST_UNVERIFIED:-} != yes ]]; }
command() {
  if [[ ${1:-} == -v && " ${TEST_MISSING_TOOLS:-} " == *" ${2:-} "* ]]; then return 1; fi
  builtin command "$@"
}
docker() { return 0; }
tailscale() {
  if [[ "$*" == 'ip -4' ]]; then printf '100.64.0.10\\n'
  else printf '{"CertDomains":["console.example.com"],"Self":{"DNSName":"console.example.com."}}'; fi
}
hive_writable_directory() { [[ ${TEST_GUIDED_CONFIGURE:-false} == true ]]; }
hive_checklist_supported() { [[ ${TEST_OLD_REGISTRY:-false} != true ]]; }
hive_checklist_recorded() {
  [[ ${TEST_REGISTRY_READ_FAIL:-false} != true ]] || return 1
  cat "$TEST_CHECKLIST"
}
hive_checklist_settle() {
  [[ ${TEST_REGISTRY_WRITE_FAIL:-false} != true ]] || return 1
  printf 'recorded %s %s\\n' "$2" "$3" >> "$TEST_LOG"
  jq --arg id "$2" --arg status "$3" 'map(if .id==$id then .status=$status else . end)' "$TEST_CHECKLIST" > "$TEST_CHECKLIST.next"
  mv "$TEST_CHECKLIST.next" "$TEST_CHECKLIST"
}
hive_checklist_print_pending() {
  jq -r '.[] | select(.status=="pending") | "still pending: " + .id' <<< "$1"
}
case "$1" in
  configure)
    HIVE_GUIDED_SETUP=true HIVE_SETUP_LOCAL=yes
    HIVE_VERSION=3.12.3 HIVE_MANIFEST="$HIVE_ROOT/releases/3.12.3.json"
    HIVE_SIGNATURE="$HIVE_MANIFEST.sig" HIVE_TRUST_KEY="$HIVE_ROOT/trust/publisher.pub"
    # The fixture verifies the published manifest signature. Skip the runtime
    # digest check so the unreleased setup code can read that immutable fixture.
    hive_manifest() { :; }
    hive_configure;;
  resume)
    HIVE_GUIDED_SETUP=${TEST_GUIDED:-true} HIVE_SETUP_LOCAL=yes
    hive_setup_resume "$2"
    printf 'managed-certificate=%s\\n' "$HIVE_SETUP_TAILSCALE";;
  certificate)
    HIVE_GUIDED_SETUP=true HIVE_SETUP_LOCAL=yes
    hive_setup_origin
    hive_setup_certificate "$2"
    printf 'certificate=%s key=%s\\n' "$HIVE_SETUP_CERTIFICATE" "$HIVE_SETUP_PRIVATE_KEY";;
  terminal)
    HIVE_GUIDED_SETUP=true HIVE_SETUP_LOCAL=yes
    hive_setup_terminal
    printf 'account=%s key=%s\\n' "$HIVE_SETUP_TERMINAL_USER" "$HIVE_SETUP_TERMINAL_KEY";;
  finish)
    export HOME=$TEST_HOME
    HIVE_GUIDED_SETUP=${TEST_GUIDED:-true} HIVE_SETUP_LOCAL=${TEST_LOCAL_SETUP:-yes} HIVE_SETUP_TAILSCALE=${TEST_TAILSCALE:-false}
    HIVE_CONFIG=$2
    HIVE_VERSION=0.1.0 HIVE_MANIFEST=/opt/reviewed/release.json HIVE_SIGNATURE=/opt/reviewed/release.json.sig HIVE_TRUST_KEY=/opt/reviewed/publisher.pub
    hive_setup_finish;;
  plan-summary)
    HIVE_CONFIG=$2 HIVE_VERSION=0.1.0
    hive_plan() { cat "$TEST_PLAN"; }
    hive_plan_summary;;
  directory)
    HIVE_GUIDED_SETUP=true HIVE_SETUP_LOCAL=yes
    hive_setup_directory /opt/example-suite;;
  *)
    hive_setup_start "$@"; printf 'guided=%s deferred=%s\\n' "$HIVE_GUIDED_SETUP" "${HIVE_SETUP_DEFERRED:-no}"
    if [[ ${TEST_CONTINUE:-} == yes ]]; then hive_setup_continue; fi;;
esac
''')

    def run(name, arguments, questions=(), expected=0, environment=None):
        log, ready = base / (name + '.calls'), base / (name + '.ready')
        transcript = base / (name + '.transcript')
        # A home with the hive command already installed, unless the case asks for none.
        home = base / (name + '.home')
        (home / '.local/bin').mkdir(parents=True, exist_ok=True)
        if (environment or {}).get('TEST_ENTRY') != 'absent':
            (home / '.local/bin/hive').write_text('#!/bin/sh\n')
            (home / '.local/bin/hive').chmod(0o755)
        request = base / (name + '.json')
        checklist = base / (name + '.checklist.json')
        checklist.write_text(json.dumps([{'id': item, 'status': 'pending'} for item in
                                        ['certificate-renewal', 'magnus-agent-enrolled', 'first-admin']]))
        request.write_text(json.dumps({
            'command': ['/usr/bin/env', f'TEST_LOG={log}', f'TEST_HOME={home}', f'TEST_READY={ready}', f'TEST_CHECKLIST={checklist}',
                        *[f'{key}={value}' for key, value in (environment or {}).items()],
                        '/bin/bash', str(fixture), str(root), *arguments],
            'questions': questions, 'transcriptFile': str(transcript), 'timeoutSeconds': 10,
        }))
        result = subprocess.run(['python3', str(root / 'scripts/suite/interactive-driver.py'), str(request)], capture_output=True, text=True)
        assert result.returncode == expected, result.stderr + transcript.read_text()
        return transcript.read_text(), log.read_text() if log.exists() else ''

    for name, args in [('plan', ['plan']), ('saved', ['install', '--config', '/opt/example.json']),
                       ('unattended', ['install', '--non-interactive']), ('help', ['--help']),
                       ('explicit-manifest', ['install', '--manifest', '/opt/release.json'])]:
        transcript, calls = run(name, args)
        assert 'guided=false' in transcript and not calls
    questions = [('Install Hive on this machine', 'yes'), ('Apply these prerequisite changes', 'yes')]
    transcript, calls = run('local', ['install', '--release', 'latest'], questions)
    assert 'guided=true' in transcript and '--controller' not in calls and '--yes' in calls
    transcript, calls = run('remote', ['install'], [('Install Hive on this machine', 'no'), ('Apply these prerequisite changes', 'yes')])
    assert '--controller' in calls
    transcript, calls = run('declined', ['install'], [('Install Hive on this machine', 'yes'), ('Apply these prerequisite changes', 'no')], expected=1)
    assert not calls and 'Prerequisites were not changed' in transcript
    # A checkout that is not the controller of a signed release never prepares the machine with
    # sudo. With --release it leaves that to the controller the launcher verifies; without one,
    # without the launcher's tools, or when the launcher stays in this checkout, it stops.
    unverified = {'TEST_UNVERIFIED': 'yes'}
    local_question = [('Install Hive on this machine', 'yes')]
    transcript, calls = run('unverified-release', ['install', '--release', 'latest'], local_question, environment=unverified)
    assert 'guided=true deferred=yes' in transcript and not calls and 'Apply these prerequisite changes' not in transcript, transcript
    transcript, calls = run('unverified-local', ['install'], local_question, expected=1, environment=unverified)
    assert not calls and 'not the controller of a signed release' in transcript and './hive.sh --release latest' in transcript
    assert 'Apply these prerequisite changes' not in transcript
    transcript, calls = run('unverified-no-tools', ['install', '--release', 'latest'], local_question, expected=1,
                            environment={**unverified, 'TEST_MISSING_TOOLS': 'jq flock'})
    assert not calls and 'needs these tools to verify a release first: jq flock.' in transcript
    assert 'sudo apt-get install -y jq util-linux' in transcript
    transcript, calls = run('unverified-stays', ['install', '--release', '3.12.3'], local_question, expected=1,
                            environment={**unverified, 'TEST_CONTINUE': 'yes'})
    assert not calls and 'the selected release runs from it' in transcript
    transcript, calls = run('verified-continue', ['install', '--release', 'latest'], questions, environment={'TEST_CONTINUE': 'yes'})
    assert 'guided=true deferred=no' in transcript and '--yes' in calls
    for name, arguments in [('directory', ['directory']), ('certificate', ['certificate', 'https://console.example.com']), ('terminal', ['terminal'])]:
        transcript, calls = run('unverified-' + name, arguments, environment=unverified)
        assert not calls and 'setup runs none of its preparation steps with sudo' in transcript, transcript
    # A guided install shows its plan in a few lines and keeps the exact plan beside its configuration.
    plan = {'installation': 'example-suite', 'release': '0.1.0', 'profile': 'full', 'origin': 'https://console.example.com',
            'hosts': {'control': {'target': 'local', 'directory': '/opt/example-suite'}},
            'console': {'host': 'control', 'bindAddress': '192.0.2.10', 'httpsPort': 443, 'magnusAgentPort': 4000},
            'components': {'oathweave': {'productVersion': '2.9.0', 'image': 'example.com/oathweave@sha256:' + '1' * 64}, 'hive-registry': {}},
            'magnusTerminal': {'gatewaySelected': True, 'grantedToInitialOperator': True},
            'inference': [{'engine': 'llamacpp', 'model': {'id': 'local-model'}, 'endpoint': 'https://models.example.com/v1'}]}
    (base / 'plan-config').mkdir()
    (base / 'plan.json').write_text(json.dumps(plan))
    transcript, _ = run('plan-summary', ['plan-summary', str(base / 'plan-config' / 'installation.json')], environment={'TEST_PLAN': str(base / 'plan.json')})
    for line in ['Installation plan: example-suite, release 0.1.0, full profile',
                 '  Console:   https://console.example.com (listens on 192.0.2.10:443)',
                 '  Host:      control: local, /opt/example-suite',
                 '  Products:  oathweave 2.9.0, hive-registry',
                 '  Magnus host agents: port 4000',
                 '  Web terminal: on, granted to the initial operator',
                 '  Inference: llamacpp local-model at https://models.example.com/v1',
                 f'  Exact plan (image digests, migrations): {base}/plan-config/plan-0.1.0.json']:
        assert line in transcript, line
    assert json.loads((base / 'plan-config' / 'plan-0.1.0.json').read_text()) == plan
    assert (base / 'plan-config' / 'plan-0.1.0.json').stat().st_mode & 0o077 == 0
    assert 'sha256' not in transcript, 'The summary printed image digests'
    # Nothing to change (the check failed only on a docker group this shell has not picked up yet):
    # no sudo question for an empty plan.
    transcript, calls = run('nothing-to-change', ['install'], [('Install Hive on this machine', 'yes')], environment={'TEST_NOTHING_TO_CHANGE': 'yes'})
    assert 'guided=true' in transcript and not calls and 'Apply these prerequisite changes' not in transcript, transcript
    transcript, calls = run('certificate', ['certificate', 'https://console.example.com'], [('Obtain the console certificate', 'yes')])
    assert 'certificate=/etc/hive/tls/console.crt key=/etc/hive/tls/console.key' in transcript and 'tailscale' in calls
    assert 'This usually takes one to two minutes' in transcript
    transcript, calls = run('other-origin', ['certificate', 'https://other.example.com'])
    assert not calls and 'certificate= key=' in transcript
    transcript, calls = run('certificate-port', ['certificate', 'https://console.example.com:8443'],
                            [('Obtain the console certificate', 'yes')])
    assert 'certificate=/etc/hive/tls/console.crt' in transcript and '--name console.example.com\n' in calls
    transcript, calls = run('certificate-origin-prefix', ['certificate', 'https://console.example.com.other.example.com'])
    assert not calls and 'certificate= key=' in transcript
    transcript, calls = run('certificate-declined', ['certificate', 'https://console.example.com'], [('Obtain the console certificate', 'no')])
    assert not calls and 'certificate= key=' in transcript
    transcript, calls = run('terminal', ['terminal'], [('Prepare that account and key', 'yes')])
    assert 'prepare-terminal.sh' in calls and 'account=hive-terminal key=/etc/hive/fleet/gateway-key' in transcript
    transcript, calls = run('terminal-declined', ['terminal'], [('Prepare that account and key', 'no')])
    assert not calls and 'account= key=' in transcript
    transcript, calls = run('directory', ['directory'], [('Create /opt/example-suite', 'yes')])
    assert '--directory /opt/example-suite' in calls
    guided_config = base / 'guided-installation.json'
    questions = [
        ('Installation name [hive]', ''), ('Installation directory on the selected host', ''),
        ('Console HTTPS origin', 'https://console.example.com:8443'), ('Product profile', 'full'),
        ('HTTPS bind address', 'tailscale'), ('HTTPS listener port [8443]', ''), ('Configuration mode', ''),
        ('Initial operator username', ''), ('Initial operator email', 'alice@example.com'),
        ('Obtain the console certificate', 'yes'), ('Deploy the Magnus web terminal gateway', 'yes'),
        ('Prepare that account and key', 'yes'), ('Grant magnus:terminal', 'no'),
        ('Deploy Ardent Project Studio', ''), ('Deploy Embermend', 'no'),
        ('Port for Magnus host agents', '4000'), ('Existing external inference HTTPS endpoint', ''),
        ('Prune old backups and rehearsals daily', ''), ('Write protected installation configuration to', str(guided_config)),
    ]
    guided_questions = questions
    transcript, _ = run('configure', ['configure'], questions,
                        environment={'TEST_GUIDED_CONFIGURE': 'true', 'XDG_CONFIG_HOME': str(base / 'config')})
    assert 'The default, "tailscale", binds to the tailnet address (100.64.0.10)' in transcript
    assert all(prompt not in transcript for prompt in ['Host SSH target', 'Host architecture',
        'Existing console certificate file', 'Protected console private key file',
        'Restricted SSH account on fleet nodes', 'Protected SSH private key file on the Magnus host'])
    selected = json.loads(guided_config.read_text())
    assert selected['hosts']['control']['target'] == 'local'
    assert selected['console']['httpsPort'] == 8443 and selected['console']['bindAddress'] == '100.64.0.10'
    assert selected['bootstrap']['certificateFile'] == '/etc/hive/tls/console.crt'
    assert selected['bootstrap']['privateKeyFile'] == '/etc/hive/tls/console.key'
    assert selected['bootstrap']['magnusGateway'] == {'sshUsername': 'hive-terminal',
        'sshPrivateKeyFile': '/etc/hive/fleet/gateway-key', 'grantTerminalToInitialOperator': False}
    transcript, calls = run('resume', ['resume', str(guided_config)])
    assert 'managed-certificate=true' in transcript and not calls
    selected['bootstrap']['privateKeyFile'] = '/opt/supplied/key.pem'
    guided_config.write_text(json.dumps(selected))
    transcript, calls = run('resume-supplied-certificate', ['resume', str(guided_config)])
    assert 'managed-certificate=false' in transcript and not calls
    config = base / 'finish-config.json'
    config.write_text(json.dumps({'components': {'magnus': {'host': 'control'}}, 'console': {'nativeListeners': [{'component': 'magnus'}]}}))
    transcript, calls = run('finish', ['finish', str(config)], [('Install the Magnus host agent', 'yes'), ('Enroll this host as a full Magnus node', 'yes')])
    assert 'magnus-agent enroll' in transcript and 'prepare-ardent' not in transcript
    assert 'recorded magnus-agent-enrolled done' in calls
    assert calls.index('recorded magnus-agent-enrolled done') < calls.index('magnus-agent enroll')
    for line in calls.splitlines():
        if 'magnus-agent install' in line or 'magnus-agent enroll' in line:
            assert '--release 0.1.0 --manifest /opt/reviewed/release.json --signature /opt/reviewed/release.json.sig --trust-key /opt/reviewed/publisher.pub' in line
    assert 'still pending: first-admin' in transcript and 'still pending: magnus-agent-enrolled' not in transcript
    finish_questions = [('Keep the HTTPS certificate current', 'yes'), ('Install the Magnus host agent', 'yes'),
                        ('Enroll this host as a full Magnus node', 'no')]
    transcript, calls = run('finish-all', ['finish', str(config)], finish_questions,
                            environment={'TEST_TAILSCALE': 'true'})
    assert 'recorded certificate-renewal done' in calls and 'recorded magnus-agent-enrolled done' in calls
    assert 'still pending: first-admin' in transcript
    assert 'still pending: certificate-renewal' not in transcript and 'still pending: magnus-agent-enrolled' not in transcript
    transcript, calls = run('finish-declined', ['finish', str(config)],
                            [('Keep the HTTPS certificate current', 'no'), ('Install the Magnus host agent', 'no')],
                            environment={'TEST_TAILSCALE': 'true'})
    assert 'recorded ' not in calls and 'still pending: magnus-agent-enrolled' in transcript and 'still pending: certificate-renewal' in transcript
    for helper, questions, expected in [
        ('certificate', finish_questions[:1], 1),
        ('agent', finish_questions[:2], 42),
        ('enroll', [*finish_questions[:2], ('Enroll this host as a full Magnus node', 'yes')], 42),
    ]:
        transcript, calls = run('finish-failed-' + helper, ['finish', str(config)], questions, expected=expected,
                                environment={'TEST_TAILSCALE': 'true', 'TEST_FAIL_HELPER': helper})
        assert ('recorded certificate-renewal done' in calls) == (helper != 'certificate')
        assert ('recorded magnus-agent-enrolled done' in calls) == (helper == 'enroll')
    for failure in ['TEST_REGISTRY_READ_FAIL', 'TEST_REGISTRY_WRITE_FAIL']:
        transcript, calls = run('finish-' + failure, ['finish', str(config)], finish_questions,
                                environment={'TEST_TAILSCALE': 'true', failure: 'true'})
        assert 'its checklist could not be updated' in transcript and 'recorded ' not in calls
        assert 'magnus-agent install' in calls
    transcript, calls = run('finish-old-registry', ['finish', str(config)], finish_questions,
                            environment={'TEST_TAILSCALE': 'true', 'TEST_OLD_REGISTRY': 'true'})
    assert 'recorded ' not in calls and 'its checklist could not be updated' not in transcript
    # Default Ardent provisioning follows successful native enrollment and keeps
    # the exact signed release context. The API lifecycle has separate shell/Node
    # regressions; these PTY cases exercise the actual guided offer and consent.
    ardent_config = base / 'finish-ardent-config.json'
    ardent_config.write_text(json.dumps({
        'components': {'magnus': {'host': 'control'}, 'hivemem': {'host': 'control'},
                       'oathweave': {'host': 'control'}},
        'console': {'nativeListeners': [{'component': 'magnus'}]},
    }))
    enroll_questions = [('Install the Magnus host agent', 'yes'),
                        ('Enroll this host as a full Magnus node', 'yes')]
    ardent_question = 'Set up Ardent and create its default assistant profile?'
    transcript, calls = run('finish-ardent-accepted', ['finish', str(ardent_config)],
                            [*enroll_questions, (ardent_question, 'yes')])
    child_calls = [line for line in calls.splitlines() if 'hive.sh' in line]
    assert len(child_calls) == 3 and 'ardent setup' in child_calls[-1]
    assert calls.index('magnus-agent enroll') < calls.index('ardent setup')
    assert '--config ' + str(ardent_config) in child_calls[-1]
    assert '--release 0.1.0 --manifest /opt/reviewed/release.json --signature /opt/reviewed/release.json.sig --trust-key /opt/reviewed/publisher.pub' in child_calls[-1]
    assert '--yes' not in child_calls[-1] and '--non-interactive' not in child_calls[-1]
    transcript, calls = run('finish-ardent-declined', ['finish', str(ardent_config)],
                            [*enroll_questions, (ardent_question, 'no')])
    assert 'ardent setup' not in calls
    for name, questions in [
        ('no-agent', [('Install the Magnus host agent', 'no')]),
        ('no-enrollment', [('Install the Magnus host agent', 'yes'),
                           ('Enroll this host as a full Magnus node', 'no')]),
    ]:
        transcript, calls = run('finish-ardent-' + name, ['finish', str(ardent_config)], questions)
        assert ardent_question not in transcript and 'ardent setup' not in calls
    transcript, calls = run('finish-ardent-without-memory', ['finish', str(config)], enroll_questions)
    assert ardent_question not in transcript and 'ardent setup' not in calls
    for name, environment in [('saved-mode', {'TEST_GUIDED': 'false'}),
                              ('remote-mode', {'TEST_LOCAL_SETUP': 'no'})]:
        transcript, calls = run('finish-ardent-' + name, ['finish', str(ardent_config)],
                                environment=environment)
        assert ardent_question not in transcript and not calls
    for helper, questions in [('enroll', enroll_questions),
                               ('ardent', [*enroll_questions, (ardent_question, 'yes')])]:
        transcript, calls = run('finish-ardent-failed-' + helper,
                                ['finish', str(ardent_config)], questions, expected=42,
                                environment={'TEST_FAIL_HELPER': helper})
        assert ('ardent setup' in calls) == (helper == 'ardent')
        if helper == 'enroll':
            assert ardent_question not in transcript
    # A tailnet console name defaults the bind address to the tailnet address, and guided
    # setup suggests the Magnus agent port; "none" still leaves it unpublished.
    default_config = base / 'guided-defaults.json'
    default_questions = [(label, '' if label in ('HTTPS bind address', 'Port for Magnus host agents') else
                          str(default_config) if label == 'Write protected installation configuration to' else answer)
                         for label, answer in guided_questions]
    run('configure-defaults', ['configure'], default_questions,
        environment={'TEST_GUIDED_CONFIGURE': 'true', 'XDG_CONFIG_HOME': str(base / 'config-defaults')})
    defaults = json.loads(default_config.read_text())
    assert defaults['console']['bindAddress'] == '100.64.0.10'
    assert defaults['console']['nativeListeners'] == [{'port': 4000, 'component': 'magnus'}]
    none_config = base / 'guided-none.json'
    none_questions = [(label, 'none' if label == 'Port for Magnus host agents' else
                       str(none_config) if label == 'Write protected installation configuration to' else answer)
                      for label, answer in guided_questions]
    run('configure-no-agent-port', ['configure'], none_questions,
        environment={'TEST_GUIDED_CONFIGURE': 'true', 'XDG_CONFIG_HOME': str(base / 'config-none')})
    assert 'nativeListeners' not in json.loads(none_config.read_text())['console']
    # The closing summary: the docker group note, the hive command offer and the Lucent pointer.
    summary_config = base / 'summary-installation.json'
    summary_config.write_text(json.dumps({
        'origin': 'https://console.example.com', 'console': {'host': 'control', 'nativeListeners': [{'component': 'magnus'}]},
        'hosts': {'control': {'target': 'local', 'directory': '/opt/hive'}},
        'components': {'magnus': {'host': 'control'}, 'ardentstudio': {'host': 'control'}},
    }))
    entry_question = 'Install the hive command in ~/.local/bin'
    transcript, calls = run('finish-summary', ['finish', str(summary_config)],
                            [('Install the Magnus host agent', 'no'), (entry_question, 'yes')],
                            environment={'TEST_ENTRY': 'absent', 'HIVE_SETUP_DOCKER_GROUP_ADDED': 'yes'})
    assert 'hive.sh entry-point install' in calls
    assert 'log out and back in (or run: newgrp docker)' in transcript
    assert 'Sign in at https://console.example.com' in transcript and '/opt/hive/config/initial-credentials.env' in transcript
    assert 'Magnus > Ardent > New Agent and select Lucent' in transcript
    transcript, calls = run('finish-summary-declined', ['finish', str(summary_config)],
                            [('Install the Magnus host agent', 'no'), (entry_question, 'no')],
                            environment={'TEST_ENTRY': 'absent'})
    assert 'entry-point install' not in calls and "Run later commands from this release's checkout" in transcript
    assert 'newgrp docker' not in transcript
    transcript, calls = run('finish-summary-installed', ['finish', str(summary_config)], [('Install the Magnus host agent', 'no')])
    assert entry_question not in transcript and 'Run later commands as hive COMMAND' in transcript
    print('Passed: guided Ardent setup follows successful enrollment and forwards signed release arguments, respects skips/consent, and propagates failures.')
    print('Passed: preparation with sudo only from the controller of a signed release; other checkouts defer to the launcher or stop.')
    print('Passed: guided local and remote preparation, consent, TLS selection, terminal setup, and no changes for saved, planning or unattended commands.')
    print('Passed: guided completion records only successful preparation steps, retains personal setup and failures, and tolerates unavailable or older registries.')
