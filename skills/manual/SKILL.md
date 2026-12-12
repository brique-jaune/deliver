---
name: manual
description: Transforme une issue GitHub (#N ou URL) ou une demande libre en pull request prête à fusionner (taille S, M ou L, worktree dédié, suivi sur l'issue, maquette si l'UI change, code en TDD, relecture, test E2E sur données préparées (sauf `e2e: false`), vérification, PR). Ne fusionne jamais, l'utilisateur valide les checks sur GitHub et fusionne lui-même.
argument-hint: "[--auto] <#issue | URL | demande>"
disable-model-invocation: true
---

# /deliver:manual

Entrée : `$ARGUMENTS`

Sortie attendue : une PR sur `main`, relue, documentée, testée de bout en bout critère par critère, `deliver-run verify` vert, que l'utilisateur n'a plus qu'à vérifier et fusionner. La session s'arrête à la PR ouverte : elle ne surveille pas la CI, dont les checks se valident sur GitHub avant la fusion. Ensuite, tant que la PR n'est pas fusionnée, la boucle de `/deliver:auto` surveille deux choses seulement, un conflit avec `main` et les commentaires d'un humain sur l'issue ou la PR, et relance la livraison en reprise dans son worktree pour les traiter.

Configuration : `.claude/deliver.json` du dépôt (`deliver-config path` donne son chemin, `deliver-config get <filtre jq>` une valeur). Les colonnes du board se désignent par rôle (`ready`, `inProgress`, `needsHuman`, `inReview`, `done`) : leurs noms viennent de `statuses`.

## Mode `--auto`

`--auto` en tête de l'entrée : la session tourne sans humain, lancée par `/deliver:auto` (conception : `${CLAUDE_PLUGIN_ROOT}/docs/design.md`). `--auto` sans issue : refuser et s'arrêter. En `--auto`, aucune question ni attente dans la conversation, et aucune validation : le plan, la spec et la maquette ne s'arrêtent pas pour un « go », la livraison enchaîne sur sa recommandation. Seul un blocage réel suit « Pause » : la colonne du rôle `needsHuman`, c'est quand la livraison a **besoin** d'une intervention, jamais pour faire trancher une question qui a une solution recommandée. Un blocage réel, c'est une question sans réponse défendable par défaut (une information que seul l'humain a, une issue qui se contredit, un choix produit sans recommandation possible), une permission refusée ou une action interdite indispensable, ou un échec qu'on ne sait pas corriger (sauf un écart du test E2E que les tours de correction n'ont pas résolu : il suit le plafond de l'étape 7). Chaque choix fait à la place de l'humain rejoint « Décisions prises pour toi » du rapport. Sans `--auto`, tout se passe dans la conversation.

## Pause (`--auto`)

1. Commiter et pousser le travail en cours sur la branche (`git push -u origin <branche>`).
2. `gh issue comment N --body-file <fichier>`, corps en français qui commence par la ligne `<!-- deliver:pause -->`, puis : l'étape atteinte, ce qui est fait, le lien du commentaire de test E2E si la pause vient de l'étape 7, ce qui change et ce qui reste hors périmètre, le plan ou la spec (chemin sur la branche), le lien de la maquette publiée en artifact s'il y en a une, ce qui bloque et pourquoi aucune solution ne peut être recommandée, et les seules questions qui bloquent, lettrées (A, B, C). Une question qui a une recommandation n'est pas posée : la recommandation s'applique et rejoint « Décisions prises pour toi ». Dernière ligne : « Réponds en commentaire puis remets le ticket en <colonne> dans le projet. », où `<colonne>` est le nom de la colonne du rôle `ready`, lu par `deliver-config get .statuses.ready` et écrit en toutes lettres.
3. `deliver-status N needsHuman`.
4. Commentaire de suivi : l'étape en ◆, ses questions sous « Questions en attente ». `deliver-run stop` (code 78 : rien à arrêter). Fin de la session : ne plus rien faire.

## Règles permanentes

- **Jamais de fusion**, ni locale ni sur GitHub, ni de la PR ni de `main` dans une autre branche que celle du travail. Une réponse ambiguë ou numérotée à un menu n'est pas un feu vert de fusion. La fusion revient à l'utilisateur.
- **Jamais d'ouverture du navigateur ni d'un gestionnaire de fichiers.** Les contrôles visuels passent par un navigateur sans interface (Playwright) et des captures lues dans la session.
- **Modèle** : la session garde le sien (`/model`). Les sous-agents d'exécution partent avec `model: "sonnet"` : explorations et tâches de l'étape 4, agent de test de l'étape 7 (remplaçant et rejeux compris). Les sous-agents de jugement gardent le modèle de la session, sans `model` : relecture de l'étape 5, relecture d'une tâche (étape 4, en L), relecture des corrections de l'étape 7, comparaison visuelle de l'étape 8. Aucun autre choix de modèle.
- **Sous-agents** : une étape ne se termine jamais avec un sous-agent encore en cours. La session attend le retour de chaque sous-agent de l'étape (premier plan, ou notification de fin s'il tourne en arrière-plan) avant de passer à l'étape suivante.
- **Enchaîner sans interrompre** : s'arrêter seulement aux validations prévues par les étapes (sans `--auto`) ou devant un blocage réel. Toute autre décision suit la recommandation et rejoint la liste « Décisions prises pour toi ».
- **Questions** : seulement celles qui bloquent, c'est-à-dire sans solution recommandée ; une question qui a une recommandation n'est pas posée, la recommandation s'applique et rejoint « Décisions prises pour toi ». Les questions qui restent partent toutes en un seul tour, chacune avec des options lettrées (A, B, C).
- **Commentaire de suivi toujours à jour** (avec une issue) : mis à jour par `deliver-progress` (voir `${CLAUDE_PLUGIN_ROOT}/skills/manual/suivi.md`) à l'entrée dans chaque étape (1 à 10), avant toute lecture, commande ou édition, une étape quittée se marquant faite dans la même mise à jour ; une étape qui ne s'applique pas (maquette sans changement d'UI) se marque sautée ; aussi avant chaque validation ou question, sur un blocage, et quand l'étape change de sous-tâche. Contenu : étape, statut, note, taille, PR, points de relecture, bilan du test E2E, questions. Après une interruption, une question de l'utilisateur ou une reprise, le resynchroniser sur l'étape réelle avant de reprendre. Une étape franchie sans mise à jour du commentaire est une faute. Un échec du script se signale dans le rapport et ne bloque pas la livraison.
- **État** : une ligne courte à chaque étape franchie (« Cadrage fait, taille M », « Serveur fini, client en cours »).
- **Git** : branche `type/sujet-court` en anglais, `type` pris dans `deliver-config get '.branchPrefixes[]'`, jamais un préfixe de nom d'utilisateur. Commits conventionnels en anglais, terminés par la ligne d'attribution, faits au fil de l'eau : aucune étape ne se termine avec du travail non commité. Jamais de `--force` sur une branche poussée.
- **Tests** : pendant le travail, seulement les tests des fichiers touchés. `deliver-run verify` complet une seule fois, à la fin (étape 8). Jamais deux suites qui partagent une ressource (base de test, par exemple, selon les conventions) en même temps.
- Les fichiers listés dans `conventions` de la configuration font foi : lire le fichier du sujet avant d'y toucher.
- **Commentaires de la livraison** : chaque commentaire qu'elle poste commence par un marqueur `<!-- deliver:… -->` (suivi, pause, test E2E, rapport). Elle ne répond jamais dans un fil de revue ni par un commentaire de PR : ses réponses aux commentaires vont dans le commentaire de rapport de l'issue. La boucle compte comme demande de retouche tout commentaire d'un humain sans marqueur : une réponse sans marqueur relancerait la livraison sur elle-même.

## Étapes

Chaque étape a son fichier, lu à son entrée, juste après la mise à jour du commentaire de suivi qui l'ouvre, et seulement alors : une étape sautée (maquette sans changement d'UI, test E2E désactivé) ne se lit pas. Une étape qui renvoie à une autre (une reprise qui entre directement à l'étape 7, par exemple, renvoie à la relecture de l'étape 5) fait lire aussi le fichier de celle-ci, s'il ne l'a pas été dans la session. Le suivi sur l'issue se lit à l'étape 1 : `${CLAUDE_PLUGIN_ROOT}/skills/manual/suivi.md`.

- 1. Entrée : `${CLAUDE_PLUGIN_ROOT}/skills/manual/etapes/1-entree.md`
- 2. Cadrage et taille : `${CLAUDE_PLUGIN_ROOT}/skills/manual/etapes/2-cadrage.md`
- 3. Maquette (seulement si l'UI change visiblement) : `${CLAUDE_PLUGIN_ROOT}/skills/manual/etapes/3-maquette.md`
- 4. Code : `${CLAUDE_PLUGIN_ROOT}/skills/manual/etapes/4-code.md`
- 5. Relecture : `${CLAUDE_PLUGIN_ROOT}/skills/manual/etapes/5-relecture.md`
- 6. Documentation : ci-dessous.
- 7. Test E2E : `${CLAUDE_PLUGIN_ROOT}/skills/manual/etapes/7-test-e2e.md`
- 8. Vérification finale : `${CLAUDE_PLUGIN_ROOT}/skills/manual/etapes/8-verification.md`
- 9. PR : `${CLAUDE_PLUGIN_ROOT}/skills/manual/etapes/9-pr.md`
- 10. Rapport : `${CLAUDE_PLUGIN_ROOT}/skills/manual/etapes/10-rapport.md`

## 6. Documentation

Reporter les changements dans les fichiers de `conventions` du sujet (le fichier d'instructions racine seulement pour une règle ou un renvoi), la spec fonctionnelle et la documentation d'architecture s'il y en a, et tout ce que les conventions demandent de tenir à jour quand un sujet change (données personnelles, variables obligatoires en production…).
