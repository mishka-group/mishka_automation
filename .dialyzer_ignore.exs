# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# gervaz's pagination handler, `use`d to change the page size of Load more, checks a page size its
# own callers never pass as nil (MishkaGervaz.Table.Web.DataLoader.PaginationHandler.load_page/5).
[
  {"lib/mishka_automation_web/run/table_pages.ex", :guard_fail}
]
