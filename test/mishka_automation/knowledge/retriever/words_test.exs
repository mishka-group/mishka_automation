# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Retriever.WordsTest do
  @moduledoc "The core `words` arm keeps the retriever contract (#232): it answers only pieces its reader may read."
  use MishkaAutomation.Test.KnowledgeRetrieverCase,
    async: true,
    module: MishkaAutomation.Knowledge.Retriever.Words
end
