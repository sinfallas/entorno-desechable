#!/usr/bin/env bats
# SPDX-License-Identifier: GPL-2.0-or-later

setup() {
  load 'helpers.bash'
  init_bats_env
}

@test "provision_lxc: executes all 6 real remote provisioning scenarios" {
  run bash "${REPO_ROOT}/tests/integration/ubuntu_provisioning.sh"
  assert_success
  assert_output --partial "OK: 6/6 escenarios reales de aprovisionamiento remoto superados."
}
