# 2. Cadrage et taille

Fichier de `/deliver:manual` (étape 2), lu à l'entrée de l'étape. Les règles permanentes et le mode `--auto` de `${CLAUDE_PLUGIN_ROOT}/skills/manual/SKILL.md` s'appliquent.

Issue préparée par `/deliver:prepare` (corps dont la première ligne commence par `<!-- deliver:prepared`) : elle sert de base au cadrage. Sa taille, ses hypothèses, sa proposition et ses acceptance criteria sont repris ; la taille et les hypothèses ne sont revues que si le code les contredit, et chaque écart rejoint « Décisions prises pour toi ». Si sa ligne « Préparation » dit des questions en attente, une question du dernier commentaire `<!-- deliver:questions -->` que ni le corps actuel ni un commentaire ultérieur d'un auteur `OWNER`, `MEMBER` ou `COLLABORATOR` ne tranche se traite comme toute question : la recommandation s'applique, sinon c'est un blocage réel. Le corps prime sur une recommandation : l'humain a pu répondre en le modifiant.

Lire la mémoire des livraisons, ce que les précédentes ont appris sur le dépôt : `deliver-memory index` (court, plafonné à 30 résumés), puis `deliver-memory show <nom>…` pour les seules notes qui touchent le sujet. Une note est un indice : le code et les conventions priment, et une note qu'ils démentent se corrige ou se retire à l'étape 10. Un échec de `deliver-memory` se signale dans le rapport et ne bloque pas la livraison.

Lire les fichiers listés par `deliver-config get '.conventions[]'` qui concernent le sujet (un dossier : les fichiers du sujet qu'il contient), la spec fonctionnelle si une règle métier change, et le code concerné. Classer :

- **S** : une seule partie du code, peu de fichiers (bug, texte, petit visuel, réglage). Pas de spec, pas de plan, pas de validation, et pas de sous-agent pour le code (les relectures à contexte neuf des étapes 5, 7 et 8 s'appliquent quand même).
- **M** : plusieurs parties (serveur et client, par exemple), ou nouveau contrat : route, schéma de données, migration, événement. Plan de 2 ou 3 étapes, écrit dans la conversation. Sous-agents seulement si deux pistes sont vraiment indépendantes.
- **L** : nouveau mode, nouveau domaine, refonte. Spec dans `docs/superpowers/specs/AAAA-MM-JJ-sujet-design.md` et plan dans `docs/superpowers/plans/AAAA-MM-JJ-sujet.md`, commités avant le code. Exécution par sous-agents.

Renommer la branche du worktree (`worktree-deliver-<N>`) en `type/sujet-court`, `type` pris dans `branchPrefixes` : `git branch -m <nouveau nom>`.

Annoncer la taille en une ligne. Si la taille réelle se révèle plus grande en cours de route, le dire et repasser par la validation 1.

**Validation 1 (M et L)** : résumé de ce qui change, de ce qui reste hors périmètre, plan (M) ou spec (L), et questions bloquantes. Attendre le « go ». En `--auto` : plan (M, `docs/superpowers/plans/AAAA-MM-JJ-sujet.md`) ou spec (L) commité et poussé, chemin dans le commentaire de suivi, puis on enchaîne sans attendre ; « Pause » seulement devant un blocage réel.
