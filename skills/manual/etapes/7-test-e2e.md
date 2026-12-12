# 7. Test E2E

Fichier de `/deliver:manual` (étape 7), lu à l'entrée de l'étape. Les règles permanentes et le mode `--auto` de `${CLAUDE_PLUGIN_ROOT}/skills/manual/SKILL.md` s'appliquent.

La fonctionnalité livrée s'essaie pour de vrai, comme le ferait un utilisateur, dans l'environnement du worktree, critère par critère. À toutes les tailles ; seule une livraison sans comportement observable à l'exécution (documentation seule, par exemple) saute l'étape, avec sa raison dans le suivi et le rapport.

**Test E2E désactivé** : à l'entrée de l'étape 7, que la livraison y arrive depuis l'étape 6 ou y reprenne, `deliver-config get --main .e2e` : la valeur du `.claude/deliver.json` du dépôt principal, comme la lit la boucle, jamais celle de la copie de la branche du worktree, qui peut être plus ancienne ou changée par la livraison elle-même. À `false` (le dépôt a désactivé le test E2E), la mise à jour du suivi qui ouvre l'étape 7 (celle qui clôt l'étape 6, en arrivant depuis l'étape 6) la marque sautée, avec pour raison « test E2E désactivé pour ce dépôt (`e2e: false`) », et rien de ce qui suit n'a lieu : aucun agent de test, aucune donnée préparée, aucun essai, aucun commentaire `<!-- deliver:e2e -->`. Avec ou sans `--auto`, reprises comprises (la clé se relit à chaque passage). La livraison passe à l'étape 8, où `deliver-run verify` ne change pas ; la PR et le rapport disent qu'aucun test E2E n'a été fait (étapes 9 et 10). À `true`, ou sans la clé, l'étape se déroule comme ci-dessous.

**Agent de test** : la session a écrit le code, elle ne l'essaie pas elle-même. Les données et les essais (points 2 et 3) partent dans un sous-agent à contexte neuf, choisi ainsi au début de l'étape :

- parmi les types d'agents que propose l'outil `Agent` dans la session (agents du dépôt, de l'utilisateur et des plugins), celui dont le nom ou la description dit qu'il fait des tests : test de bout en bout, E2E, recette, QA, essais d'acceptance, Playwright. S'il y en a plusieurs, celui qui parle d'essais de bout en bout ou d'acceptance plutôt que de tests unitaires ; à égalité, un agent du dépôt passe avant un agent de l'utilisateur, qui passe avant un agent de plugin ;
- aucun : `general-purpose`.

Il part avec `model: "sonnet"`, quel que soit son type, comme son remplaçant et chaque agent de rejeu. Le type retenu (ou « general-purpose, aucun agent de test trouvé ») va dans le suivi, le commentaire de test E2E et le rapport. Un agent retenu qui échoue (outils qui manquent pour atteindre l'environnement, refus, sortie sans tableau) est remplacé une fois par `general-purpose`, et le rapport le dit.

- Brief : seulement la matière brute : les critères (point 1), tels quels et dans leur ordre ; le chemin du worktree, son adresse ou la commande à essayer, le commit `<sha court>` à essayer ; les fichiers de `conventions` qui disent comment peupler la base et lancer l'environnement ; le chemin d'un dossier du scratchpad de la session pour le script de données et les captures ; si des captures de preuve sont attendues (point 3) ; et les règles des points 2 et 3 ci-dessous, plus celle des cas limites hors critère du point 1. Jamais de résumé du code, des choix faits ni de ce qui serait fragile : l'agent se fait son idée depuis l'application, comme un utilisateur.
- Mission : préparer les données (point 2), essayer chaque critère (point 3) et rendre, pour chaque critère, la procédure suivie, le résultat constaté, les chemins des captures avec ce que chacune montre s'il y en a, et la conformité (« Conforme », « Non conforme » avec l'écart, « Non testé » avec sa raison), plus les données créées (quoi, combien, par quel moyen) et le chemin du script de données. Il ne modifie ni le code ni les tests, ne commite pas, ne pousse pas ; seul le script de données s'écrit, dans le scratchpad. Un blocage (base injoignable, environnement arrêté) se rend tel quel, sans contournement.
- La session attend son retour (premier plan, ou notification de fin), relit les captures qu'il cite, puis traite les écarts (point 4). Chaque rejeu après correction part dans un nouvel agent du même type, avec le même brief réduit aux critères à rejouer et le commit corrigé, qui remet d'abord les données dans leur état de départ avec le script.

1. **Critères** : issue préparée, ses acceptance criteria, tous, dans leur ordre et tels quels. Sinon, les critères déduits au cadrage de l'issue ou de la demande, un par comportement attendu, chacun préfixé « déduit : ». Un critère déduit décrit un comportement que l'utilisateur voit, et sa portée s'arrête là : jamais l'ensemble des entrées possibles d'un réglage ou d'un format (« toute écriture JSON du réglage »). Ses cas limites sont ceux que l'issue ou la demande nomme, écrits dans le critère et essayés à chaque essai du critère. Pour tout critère, déduit ou non, l'agent de test peut essayer d'autres cas limites au premier passage, hors critère : un écart sur l'un d'eux ne change pas la conformité du critère, ne se corrige pas et n'ouvre aucun tour (point 4) ; il est cité dans la colonne « Résultat » et va dans le rapport, sous « Suites possibles ».
2. **Données** (par l'agent de test) : peupler la base de l'environnement du worktree (démarré à l'étape 1) avec tout ce qu'il faut pour utiliser la fonctionnalité et atteindre chaque critère, cas limites compris : comptes et rôles, enregistrements liés, états de départ, volumes. Par les moyens du projet que disent les conventions (seed, fixtures, script, API, client de la base), sinon par le code du projet (modèles, ORM). Jamais la base du dépôt principal, une base partagée ou de production, ni la base de test d'une suite qui tourne. Le script de données vit dans le scratchpad de la session, rejouable sans créer de doublon, et n'est commité que si les conventions le demandent. Aucun moyen d'atteindre la base de l'environnement du worktree (pas d'environnement, base injoignable, ni convention ni code pour l'écrire) : blocage réel. Les données restent en place après l'étape : elles servent aussi aux essais de l'humain (« Tester sur tes appareils »).
3. **Essais** (par l'agent de test) : chaque critère s'essaie de bout en bout par le chemin de l'utilisateur, sur le code commité : navigateur sans interface (Playwright) sur l'adresse du worktree pour une page, capture lue par l'agent puis par la session ; requête HTTP pour une API ; commande pour un outil en ligne de commande. **Captures de preuve**, seulement si la livraison change ce que l'utilisateur voit ou fait dans une interface (même règle que la maquette : l'UI change visiblement). Une refacto, un ajout côté serveur, une API, une tâche de fond ou un outil en ligne de commande n'en ont aucune, même si un critère s'essaie en passant par une page. Le brief dit à l'agent si des captures sont attendues. Quand elles le sont, chaque critère dont le résultat se voit dans l'interface a au moins une capture qui montre le résultat constaté, plus celles des étapes du parcours qui en font la preuve (formulaire rempli avant l'envoi, message affiché), prises sur le commit essayé et nommées `ac<n>-<étape>.png` dans le dossier du scratchpad donné par le brief. Un critère rejoué après correction garde les captures du rejeu, pas celles de l'écart. Sans capture, le résultat constaté (réponse, sortie, état relu dans la base), abrégé, va dans la colonne « Résultat ». Le résultat se constate (page affichée, réponse, état relu dans la base), il ne se déduit jamais du code, et un test automatisé ne remplace pas l'essai. Un critère qu'aucun essai ne peut atteindre dans l'environnement du worktree (service externe réel, délai de plusieurs jours…) est « Non testé », avec sa raison, et va sous « ce qui n'a pas été vérifié ».
4. **Écart** : les critères non conformes se corrigent sans demander, par la session, en **tours**. Un tour traite ensemble tous les écarts ouverts à son début : correction de chacun, un rejeu, une relecture des corrections. **Au plus 2 tours après le premier passage.** Ce compteur est propre à l'étape 7 (la comparaison visuelle de l'étape 8 a le sien) et repart de zéro à chaque nouveau passage de l'étape (reprise après une pause, retouche après la PR), mais pas pour un rejeu venu de l'étape 8, qui compte dans le plafond en cours.
   - Correction : pour chaque écart, d'abord un test automatisé qui le reproduit, constaté en échec, puis le code, les tests touchés et un commit `fix: …`.
   - Rejeu : les critères corrigés se rejouent, cas limites nommés compris, avec ceux des critères que les corrections touchent, sur des données remises dans leur état de départ, par un nouvel agent de test.
   - Relecture des corrections : la session a écrit ces corrections ; après le rejeu, celles du tour partent ensemble dans une relecture à contexte neuf, avec le brief, la mission et le modèle de l'étape 5 (`${CLAUDE_PLUGIN_ROOT}/skills/manual/etapes/5-relecture.md`) mais sur les seuls commits du tour (`git diff <commit d'avant le tour>..HEAD`), plus la définition du point majeur ci-dessous, que le relecteur applique pour classer ses points. La session suit son classement.
   - Ce qui ouvre le tour suivant : un critère encore non conforme au rejeu, ou un point majeur de la relecture, c'est-à-dire un critère de l'issue ou de la demande non tenu, une régression, une perte de données ou un risque de sécurité. Rien d'autre. Un point mineur ne se corrige pas, ne se rejoue pas et ne se relit pas : il va dans le rapport, sous « Suites possibles ». Un point écarté l'est avec sa raison, reportée dans la PR.
   - Plafond : le tour 2 fini, aucun tour ne s'ouvre plus et l'étape se clôt. Ce qui reste ne se corrige pas : un critère encore non conforme au rejeu du tour 2, ou qu'un point majeur de sa relecture dit non tenu, garde « Non conforme » dans le tableau, jamais une PR qui le dit conforme ; lui et les points majeurs encore ouverts, de cette relecture ou d'une précédente que le tour 2 n'a pas réglés (régression, perte de données, risque de sécurité), vont dans la PR, dans le rapport et dans le suivi, sous « Défauts connus », un par ligne avec `fichier:ligne` s'il y en a un. Sans `--auto` aussi, l'étape se clôt ainsi, sans question : le tableau et les défauts connus vont dans la conversation avant la PR.
   - Le commentaire de suivi dit le tour en cours (voir `${CLAUDE_PLUGIN_ROOT}/skills/manual/suivi.md`).

   Un écart insoluble est un blocage réel : cause hors du code de la livraison (service, donnée ou outil qu'elle ne maîtrise pas), ou comportement attendu que ni l'issue ni le code ne tranchent. Un écart que les tours n'ont pas résolu n'en est pas un : il suit le plafond. Sans `--auto`, il devient une question dans la conversation, tableau à l'appui ; en `--auto`, le commentaire de test E2E est posté, puis « Pause ».
5. **Commentaire** : avec une issue, à la fin de l'étape (tous les critères conformes ou non testés, plafond de tours atteint, ou devant un blocage), `gh issue comment N --body-file <fichier>`, corps en français, fichier dans le scratchpad :

```markdown
<!-- deliver:e2e -->
### Test E2E

Environnement : worktree `deliver-N`, commit `<sha court>`, <adresse ou commande essayée>
Agent de test : `<type>` (ou `general-purpose`, aucun agent de test trouvé)
Données préparées : <ce qui a été créé, combien, par quel moyen>

| AC testé | Procédure | Résultat | Conformité |
|---|---|---|---|
| AC1 : <critère> | 1. <action><br>2. <action> | <ce qui a été constaté> | Conforme |
| AC2 : <critère> | 1. <action> | <ce qui a été constaté après correction> | Conforme après correction |
| AC3 : <critère> | 1. <action> | <ce qui a été constaté> | Non conforme |
| AC4 : <critère> | aucune | <raison> | Non testé |

**Corrections**

- AC2 : <écart constaté>, corrigé par <sha court>, rejoué conforme.

**Défauts connus**

- AC3 : <écart constaté>, laissé par le plafond de tours (<`fichier:ligne` s'il y en a un>).

<details>
<summary>Captures (<nombre>)</summary>

**AC1 : <critère>**

![AC1 : <ce que montre la capture>](<URL donnée par deliver-captures>)

**AC2 : <critère>**

![AC2 : <ce que montre la capture>](<URL>)

</details>
```

Conformité : « Conforme », « Conforme après correction », « Non testé », et « Non conforme » seulement dans le commentaire posté devant un blocage ou au plafond de tours (le critère va alors sous « Défauts connus »). Dans une cellule, `|` s'écrit `\|` et un saut de ligne `<br>`. Le bloc « Corrections » n'apparaît que s'il y en a eu, le bloc « Défauts connus » que si le plafond de tours en laisse. La section dépliable « Captures » n'apparaît que s'il y a des captures de preuve : juste avant de poster, `deliver-captures N <capture>...` publie toutes les captures retenues (sur la branche `deliver-e2e-captures` de origin, jamais fusionnée, sans toucher à la branche du travail) et affiche une URL par capture, dans l'ordre donné ; chaque image s'écrit avec la sienne, sous le titre de son critère, dans l'ordre des critères, avec un texte alternatif qui dit ce qu'elle montre. Le script en échec : le commentaire part quand même, la section dépliable dit « Captures non publiées : <message du script> », et le rapport le reprend sous « ce qui n'a pas été vérifié ». Un commentaire posté ne se modifie plus : un nouveau passage de l'étape (reprise, retouche, correction de l'étape 8 qui touche un critère) poste un nouveau commentaire. Sans issue, le même tableau va dans la conversation, puis dans le corps de la PR et dans le rapport ; les captures, non publiées, y sont citées par leur chemin.
