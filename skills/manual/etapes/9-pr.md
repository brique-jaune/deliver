# 9. PR

Fichier de `/deliver:manual` (étape 9), lu à l'entrée de l'étape. Les règles permanentes et le mode `--auto` de `${CLAUDE_PLUGIN_ROOT}/skills/manual/SKILL.md` s'appliquent.

- `git push -u origin <branche>`.
- `gh pr create --base main`, titre en commit conventionnel anglais.
- Corps :

```markdown
## Summary
<ce qui change, en puces, côté utilisateur puis côté technique>

## Decisions taken for you
1. <décision>. Si c'est faux : <conséquence>.

## Test plan
- [x] `<commande verify>` : vert
- [x] Test E2E : <n>/<total> critères conformes (<lien du commentaire de test E2E>), case vide si un critère reste non conforme
- [x] <tests ajoutés, e2e, contrôle visuel contre la maquette>
- [x] <acceptance criterion> : <Conforme ou Conforme après correction>
- [ ] <acceptance criterion> : Non testé, <raison>
- [ ] <acceptance criterion> : Non conforme, laissé par le plafond de tours (voir Known defects)
- [ ] <ce qui n'a pas été vérifié>

## Known defects
- <critère non conforme ou point majeur laissé par le plafond de tours de l'étape 7> (`fichier:ligne`)

## E2E test
<sans issue seulement : le tableau de l'étape 7, avec ses données préparées et ses corrections>

Closes #N

🤖 Generated with [Claude Code](https://claude.com/claude-code)
```

`<commande verify>` est la valeur de `deliver-config get .commands.verify`. Test E2E désactivé (`e2e: false`) : la ligne « Test E2E » devient une case vide, « Test E2E : désactivé pour ce dépôt (`e2e: false`), aucun critère essayé », et les critères n'y sont pas repris un par un, puisque aucun essai ne les a constatés. `Closes #N` seulement si l'entrée était une issue, et `Refs #N` à sa place si un critère reste non conforme : la fusion ne ferme pas une issue dont un critère n'est pas tenu. Les points de relecture écartés vont sous « Decisions taken for you ». Chaque critère du test E2E est repris dans « Test plan » avec sa conformité ; issue préparée : ce sont ses acceptance criteria, et les cases du corps de l'issue ne sont pas modifiées. La section « E2E test » n'existe que sans issue (avec une issue, le tableau est dans son commentaire de test E2E, dont le lien suffit). La section « Known defects » n'existe que s'il en reste (« Défauts connus » de l'étape 7).

Puis directement l'étape 10 : aucune surveillance des checks de la PR.
