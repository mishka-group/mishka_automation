# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# A `use Ash.Resource, …` header names the same repo, domain, data layer, authorizer and
# extensions in every resource; it is the declaration Ash asks for, not logic to share, so the
# clone check skips `use` calls.
%{excluded_macros: [:use]}
