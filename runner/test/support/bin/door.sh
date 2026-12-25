# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# What the stand-ins ask at the door of their try. `task` is the folder of the task.

ask() {
  curl --silent --max-time 10 --unix-socket "$task/door/s" --header 'content-type: application/json' \
    --data "$2" "http://door$1"
}

hand_in() {
  ask /hub '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"tasks.submit","arguments":{}}}' >/dev/null
}

# One answer of the model, by the path of its wire.
think() { ask "/model$1" '{"model":"small","max_tokens":100,"messages":[]}' >/dev/null; }
