# Handoff: A site's own categories of skills

2027-01-01, issue #435.

- **Done**:
  - `MishkaAutomation.Skills.Categories.list/2` is the one list of a site's categories: shipped, added (`SkillCategory`),
    for every site, and the plugins'. The chips, the forms, the search, the import task and the agents read it.
  - `Changes.SkillInCategory` puts a skill in one as it is written, `new_category` adds one in the same transaction.
  - `SkillCategory :destroy` moves its skills to `move_to` under a lock (`Changes.SkillCategoryEmptied`).
  - `SkillCategoryOrder` holds the order and the hidden ones of a scope.
  - "Manage categories" is `MishkaAutomationWeb.Library.CategoryWindow`; the field is `Library.CategoryPicker`.
- **Rules to keep**:
  - `Skill.category` is a value, never a name to show: `Categories.name/2` gives the name.
  - A page's event that begins with `category_` goes to `CategoryWindow.handle/3`.
  - An own category is found by its row, a plugin's by `"plugin:"` and its name, so a plugin that goes leaves its skills in it.
- **Hosts**: two new tables, so `mix ash.codegen` and `mix ash.migrate`. No row of a skill changes.
- **Files for agents**: `GLOSSARY.md`, `CHANGELOG.md`, `docs/ai.md`, `docs/testing-plugins.md` and guide 09 updated. `TODO.md`
  and an ADR not needed: nothing is left open, and ADR 0027 holds the twins.
- **Guessed**: that a site which arranged its own list keeps it when the one for every site changes later; that of two people
  who change the order at the same moment the last one stands; that an agent needs a person to delete a category.
- **Next**: the pictures of guide 09 that show the Skills card and New skill.
- **Questions for the owner**: none.
