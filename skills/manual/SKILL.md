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

## Suivi sur l'issue

Avec une issue en entrée (manuel ou `--auto`), l'issue porte trois sortes de commentaires de `/deliver:manual` :

1. **Le commentaire de suivi**, créé à l'entrée et réécrit à chaque étape, pour qu'on sache sur l'issue exactement où en est la livraison. Toujours par `deliver-progress N <fichier>` (corps entier dans un fichier du scratchpad de la session, jamais dans le dépôt) : le script ajoute le marqueur `<!-- deliver:progress -->` et l'heure de mise à jour, crée le commentaire la première fois et modifie ensuite toujours le même, reprises comprises. **Ne jamais écrire soi-même une heure nouvelle** (la session n'a pas d'horloge, une heure tapée est inventée) : chaque heure qui change à cette mise à jour (« démarrée à », début ou fin d'une étape) s'écrit `{{heure}}`, que le script remplace par l'heure réelle (heure de Paris). Il affiche l'heure écrite (`suivi de #N à jour (HH:MM)`) : la reporter telle quelle dans le corps gardé pour les mises à jour suivantes, à la place des `{{heure}}`. Les heures déjà écrites se recopient, jamais ne se corrigent ni ne s'estiment.
2. **Le commentaire de test E2E**, à la fin de l'étape 7 (voir « 7. Test E2E ») : un nouveau à chaque passage de l'étape, jamais une modification d'un ancien.
3. **Le commentaire de rapport**, à l'étape 10 seulement.

Corps du commentaire de suivi, en français, toujours entier (chaque mise à jour réécrit tout) :

```markdown
### Suivi de la livraison

**Où j'en suis** : étape 4/10, Code, en cours : serveur fini, client en cours

Taille M · PR #76 · démarrée à 14:05

**Ce que je fais**

<récap en quelques lignes : à l'entrée, ce que demande l'issue ; dès le cadrage, ce qui change pour l'utilisateur puis côté technique, et ce qui reste hors périmètre ; mis à jour si le périmètre change>

**Étapes**

- ✓ 1. Entrée (14:05 → 14:08)
- ✓ 2. Cadrage et taille (14:08 → 14:20) : taille M, plan dans docs/superpowers/plans/…
- – 3. Maquette (sautée)
- ▶ 4. Code (depuis 14:20) : serveur fini, client en cours
- ○ 5. Relecture
- ○ 6. Documentation
- ○ 7. Test E2E
- ○ 8. Vérification finale
- ○ 9. PR
- ○ 10. Rapport

**Relecture**

- ✓ ~~[majeur] Verrou manquant~~ · corrigé
- • [mineur] Nom peu clair · à corriger
- – [mineur] Test redondant · écarté

**Test E2E** : 4/5 conformes, 1 corrigé puis conforme, 1 tour sur 2 · <lien du commentaire de test E2E>

**PR** : <lien de la PR>

**Questions en attente**

- <question> : A. <option> (recommandé) · B. <option>
```

- Marques des étapes : ○ à venir, ▶ en cours, ◆ attend une réponse, ✓ faite, – sautée, ✗ bloquée. La note d'une étape dit sa sous-tâche en cours (« serveur fini, client en cours ») ; « Où j'en suis » reprend l'étape ouverte et sa note.
- Tours de correction : à l'étape 7, la note commence par le passage en cours, « premier passage », puis « tour 1/2 » ou « tour 2/2 » dès qu'une correction ouvre un tour (« ▶ 7. Test E2E (depuis 15:02) : tour 2/2, rejeu de AC2 »). Une fois l'étape close, le nombre de tours faits va dans le bloc « Test E2E » (« 1 tour sur 2 », ou « sans tour » si tout était conforme au premier passage), plus dans la note. À l'étape 8, la comparaison visuelle suit la même règle avec son propre compteur (« comparaison visuelle, tour 1/2 »).
- Les blocs « Relecture », « Test E2E », « Défauts connus », « PR » et « Questions en attente » n'apparaissent qu'une fois qu'ils ont un contenu : points de relecture dès l'étape 5 (criticité, titre, état, rayés une fois corrigés), bilan (conformes, corrigés, non conformes, non testés, tours faits), défauts connus que laisse le plafond de tours (un par ligne), et lien du dernier commentaire de test E2E dès l'étape 7, lien de la PR dès l'étape 9, questions seulement pendant une attente (validation, maquette, blocage, pause).
- Reprise : partir du commentaire de suivi existant (lu avec les commentaires de l'issue à l'étape 1), en gardant les heures des étapes déjà faites (une heure qui manque reste absente, jamais devinée). Un ancien suivi se réécrit sur ce modèle à 10 étapes : l'étape « CI » et le bloc « **CI** » disparaissent s'il y en a, l'étape « Test E2E » s'insère en 7 (à venir, ou sautée si la PR est déjà ouverte et que la reprise ne touche aucun critère, ou si le dépôt l'a désactivée, voir « 7. Test E2E »), les étapes suivantes se décalent jusqu'à « Rapport » en 10.

## Règles permanentes

- **Jamais de fusion**, ni locale ni sur GitHub, ni de la PR ni de `main` dans une autre branche que celle du travail. Une réponse ambiguë ou numérotée à un menu n'est pas un feu vert de fusion. La fusion revient à l'utilisateur.
- **Jamais d'ouverture du navigateur ni d'un gestionnaire de fichiers.** Les contrôles visuels passent par un navigateur sans interface (Playwright) et des captures lues dans la session.
- **Modèle** : celui de la session (`/model`). Ne jamais passer `model` à un agent, ne jamais choisir un modèle par étape.
- **Sous-agents** : une étape ne se termine jamais avec un sous-agent encore en cours. La session attend le retour de chaque sous-agent de l'étape (premier plan, ou notification de fin s'il tourne en arrière-plan) avant de passer à l'étape suivante.
- **Enchaîner sans interrompre** : s'arrêter seulement aux validations prévues ci-dessous (sans `--auto`) ou devant un blocage réel. Toute autre décision suit la recommandation et rejoint la liste « Décisions prises pour toi ».
- **Questions** : seulement celles qui bloquent, c'est-à-dire sans solution recommandée ; une question qui a une recommandation n'est pas posée, la recommandation s'applique et rejoint « Décisions prises pour toi ». Les questions qui restent partent toutes en un seul tour, chacune avec des options lettrées (A, B, C).
- **Commentaire de suivi toujours à jour** (avec une issue) : mis à jour par `deliver-progress` (voir « Suivi sur l'issue ») à l'entrée dans chaque étape (1 à 10), avant toute lecture, commande ou édition, une étape quittée se marquant faite dans la même mise à jour ; une étape qui ne s'applique pas (maquette sans changement d'UI) se marque sautée ; aussi avant chaque validation ou question, sur un blocage, et quand l'étape change de sous-tâche. Contenu : étape, statut, note, taille, PR, points de relecture, bilan du test E2E, questions. Après une interruption, une question de l'utilisateur ou une reprise, le resynchroniser sur l'étape réelle avant de reprendre. Une étape franchie sans mise à jour du commentaire est une faute. Un échec du script se signale dans le rapport et ne bloque pas la livraison.
- **État** : une ligne courte à chaque étape franchie (« Cadrage fait, taille M », « Serveur fini, client en cours »).
- **Git** : branche `type/sujet-court` en anglais, `type` pris dans `deliver-config get '.branchPrefixes[]'`, jamais un préfixe de nom d'utilisateur. Commits conventionnels en anglais, terminés par la ligne d'attribution, faits au fil de l'eau : aucune étape ne se termine avec du travail non commité. Jamais de `--force` sur une branche poussée.
- **Tests** : pendant le travail, seulement les tests des fichiers touchés. `deliver-run verify` complet une seule fois, à la fin (étape 8). Jamais deux suites qui partagent une ressource (base de test, par exemple, selon les conventions) en même temps.
- Les fichiers listés dans `conventions` de la configuration font foi : lire le fichier du sujet avant d'y toucher.
- **Commentaires de la livraison** : chaque commentaire qu'elle poste commence par un marqueur `<!-- deliver:… -->` (suivi, pause, test E2E, rapport). Elle ne répond jamais dans un fil de revue ni par un commentaire de PR : ses réponses aux commentaires vont dans le commentaire de rapport de l'issue. La boucle compte comme demande de retouche tout commentaire d'un humain sans marqueur : une réponse sans marqueur relancerait la livraison sur elle-même.

## 1. Entrée

1. `deliver-config check`. Un échec : s'arrêter en relayant son message et en disant de lancer `/deliver:setup`. En `--auto` aussi : sans configuration, aucune pause n'est possible, la session s'arrête sur ce message.
2. `#N` ou URL d'issue : `gh issue view N --comments`. Sinon, le texte est la demande.
3. Worktree, toujours : d'abord `git fetch origin`, pour que `origin/main` soit à jour avant de créer ou d'utiliser le worktree. Puis, si la session n'est pas déjà dans un worktree (`git rev-parse --git-dir` égal à `git rev-parse --git-common-dir`), `EnterWorktree` avec `name: deliver-<N>` (`deliver-<sujet-court>` sans issue), ou avec `path` si `.claude/worktrees/deliver-<N>` existe déjà. Nouvelle livraison (branche du worktree sans commit propre, `git log origin/main..` vide) : `git merge --ff-only origin/main`, pour que la branche parte de `origin/main` à jour même si le worktree a été créé depuis une référence plus ancienne (par la boucle, ou avec `worktree.baseRef` à `head`). Le dépôt principal n'est jamais modifié.
4. Environnement du worktree : `deliver-run worktreeSetup` pour une nouvelle livraison, `deliver-run resume` pour une reprise (voir 6) ; code 78 : rien à faire. Un échec qu'on ne sait pas corriger est un blocage réel. Toute commande du projet vise ensuite l'environnement de ce worktree, comme le disent les conventions.
5. Avec une issue : `deliver-status N inProgress` (colonne du rôle `inProgress` ; un échec se signale dans le rapport et ne bloque pas la livraison), puis le commentaire de suivi : récap de ce que demande l'issue, étape 1 en cours (une reprise le met à jour, voir « Suivi sur l'issue »).
6. Reprise, si la branche du worktree a des commits propres (`git log origin/main..` non vide) ou si l'issue a un commentaire `<!-- deliver:pause -->`, `<!-- deliver:stalled -->`, `<!-- deliver:stopped -->` ou `<!-- deliver:done -->` :
   - relire les commentaires de l'issue après le dernier marqueur `<!-- deliver:pause -->`, `<!-- deliver:stalled -->` ou `<!-- deliver:done -->` (tous, s'il n'y en a aucun) ; un `<!-- deliver:stopped -->` ne sert pas de repère : les réponses postées avant un arrêt d'urgence restent à traiter. Ce sont les réponses, elles priment sur le plan d'origine. Seuls comptent les commentaires d'auteurs `OWNER`, `MEMBER` ou `COLLABORATOR` (`gh issue view N --json comments --jq '.comments[] | {author: .author.login, association: .authorAssociation, body}'`) ; un autre est ignoré et signalé dans la PR ;
   - relire la PR de la branche s'il y en a une : `gh pr view --comments`, revues (`gh pr view --json reviews`), commentaires de revue (`gh api repos/{owner}/{repo}/pulls/<numéro>/comments`), et son état de fusion (`gh pr view --json mergeable`) : `CONFLICTING`, c'est un conflit avec `main` à résoudre, signalé ou non ; une CI rouge ne se traite que si elle est signalée dans ces commentaires ou dans ceux de l'issue, sans relire ni surveiller les checks : le commentaire dit ce qui échoue, et s'il ne suffit pas pour corriger, c'est un blocage réel (« Pause » en `--auto`, qui demande l'extrait du journal) ;
   - `git log origin/main..` pour savoir ce qui est fait ;
   - worktree sale : commiter le travail en cours (`chore: wip`) avant de reprendre ;
   - resynchroniser le commentaire de suivi et reprendre à l'étape où le travail s'était arrêté (après une PR prête : étapes 4 à 9 pour une revue ou une CI rouge signalées en commentaire, ou pour un conflit, le test E2E de l'étape 7 ne rejouant que les critères que la retouche touche, sautée avec sa raison s'il n'y en a aucun ou si le dépôt l'a désactivée (voir « 7. Test E2E ») ; des commentaires qui ne demandent aucun changement (approbation, remerciement, question déjà répondue) mènent directement à l'étape 10, avec un rapport court qui dit pourquoi rien ne change ; conflit : `git merge origin/main` dans la branche, résolution, tests touchés, jamais de rebase sur une branche poussée ; l'étape 9 ne fait alors que pousser sur la PR existante, sans `gh pr create` ; puis étape 10, nouveau rapport). Après une pause posée à l'étape 7, l'étape 7 reprend entière : données préparées à nouveau, tous les critères rejoués, nouveau commentaire de test E2E ; sauf si le dépôt a désactivé le test E2E depuis, l'étape est alors sautée. La reprise ne surveille pas la CI non plus.

## 2. Cadrage et taille

Issue préparée par `/deliver:prepare` (corps dont la première ligne commence par `<!-- deliver:prepared`) : elle sert de base au cadrage. Sa taille, ses hypothèses, sa proposition et ses acceptance criteria sont repris ; la taille et les hypothèses ne sont revues que si le code les contredit, et chaque écart rejoint « Décisions prises pour toi ». Si sa ligne « Préparation » dit des questions en attente, une question du dernier commentaire `<!-- deliver:questions -->` que ni le corps actuel ni un commentaire ultérieur d'un auteur `OWNER`, `MEMBER` ou `COLLABORATOR` ne tranche se traite comme toute question : la recommandation s'applique, sinon c'est un blocage réel. Le corps prime sur une recommandation : l'humain a pu répondre en le modifiant.

Lire la mémoire des livraisons, ce que les précédentes ont appris sur le dépôt : `deliver-memory index` (court, plafonné à 30 résumés), puis `deliver-memory show <nom>…` pour les seules notes qui touchent le sujet. Une note est un indice : le code et les conventions priment, et une note qu'ils démentent se corrige ou se retire à l'étape 10. Un échec de `deliver-memory` se signale dans le rapport et ne bloque pas la livraison.

Lire les fichiers listés par `deliver-config get '.conventions[]'` qui concernent le sujet (un dossier : les fichiers du sujet qu'il contient), la spec fonctionnelle si une règle métier change, et le code concerné. Classer :

- **S** : une seule partie du code, peu de fichiers (bug, texte, petit visuel, réglage). Pas de spec, pas de plan, pas de validation, et pas de sous-agent pour le code (les relectures à contexte neuf des étapes 5, 7 et 8 s'appliquent quand même).
- **M** : plusieurs parties (serveur et client, par exemple), ou nouveau contrat : route, schéma de données, migration, événement. Plan de 2 ou 3 étapes, écrit dans la conversation. Sous-agents seulement si deux pistes sont vraiment indépendantes.
- **L** : nouveau mode, nouveau domaine, refonte. Spec dans `docs/superpowers/specs/AAAA-MM-JJ-sujet-design.md` et plan dans `docs/superpowers/plans/AAAA-MM-JJ-sujet.md`, commités avant le code. Exécution par sous-agents.

Renommer la branche du worktree (`worktree-deliver-<N>`) en `type/sujet-court`, `type` pris dans `branchPrefixes` : `git branch -m <nouveau nom>`.

Annoncer la taille en une ligne. Si la taille réelle se révèle plus grande en cours de route, le dire et repasser par la validation 1.

**Validation 1 (M et L)** : résumé de ce qui change, de ce qui reste hors périmètre, plan (M) ou spec (L), et questions bloquantes. Attendre le « go ». En `--auto` : plan (M, `docs/superpowers/plans/AAAA-MM-JJ-sujet.md`) ou spec (L) commité et poussé, chemin dans le commentaire de suivi, puis on enchaîne sans attendre ; « Pause » seulement devant un blocage réel.

## 3. Maquette (seulement si l'UI change visiblement)

- Maquette dans un artifact (skills `artifact-design` et `frontend-design`).
- Une vue existante se maquette en recopiant la géométrie réelle de son code (styles et composants), puis en n'ajoutant que la différence. Réutiliser les composants et les briques de style existants au lieu d'en redessiner.
- Respecter les conventions de design du projet (fichiers de `conventions`) ; aucun texte qui énonce l'évidence.
- Rendre la maquette en local et vérifier la capture avant de la montrer. Itérer jusqu'à validation.
- En M et L, enregistrer les captures validées à côté de la spec ou du plan.

**Validation 2** : la maquette validée. Un petit visuel de taille S n'a pas d'artifact : une capture du résultat suffit dans le rapport. En `--auto` : maquette publiée en artifact, contrôlée sur sa capture, captures commitées à côté de la spec ou du plan, lien dans le commentaire de suivi et dans le rapport, puis on enchaîne sans attendre ; « Pause » seulement devant un blocage réel.

## 4. Code

- Test d'abord : écrire le test, constater son échec, puis le code.
- Seulement les tests des fichiers touchés, lancés comme le disent les conventions (filtre du lanceur de tests, lint de la partie touchée).
- Un commit par étape cohérente.

### Mode sous-agents : paralléliser tout ce qui peut l'être

Tout ce qui ne dépend pas d'un autre résultat part dans **le même message** :

- Explorations de départ : une par partie du code concernée, en parallèle.
- **Tâches qui partagent une ressource** (selon les conventions, par exemple une base de test commune) : dans le worktree de la livraison seulement, sur son environnement, une à la fois.
- **Autres tâches indépendantes** : chacune dans son propre worktree de tâche (`git worktree add <racine du dépôt principal>/.claude/worktrees/<nom>-<tâche> -b <branche>-<tâche>`), chaque chemin de `deliver-config get '.taskWorktreeLinks[]'` en lien symbolique vers celui du worktree de la livraison, jamais commité. Ces tâches tournent en parallèle entre elles et en parallèle des tâches du worktree de la livraison. Dans ces worktrees de tâche, aucune commande de l'environnement du projet (`deliver-run` compris) : seulement les tests et le lint de la tâche.
- La relecture d'une tâche du plan tourne en parallèle de la tâche suivante du plan. Ce parallélisme s'arrête à l'étape 4 : toutes les tâches et leurs relectures sont rendues et intégrées avant l'étape 5.
- Intégration : fusion ou cherry-pick des branches de worktree dans la branche du travail, puis suppression des worktrees et des branches temporaires, en laissant intacts les chemins de `taskWorktreeLinks` du worktree de la livraison.
- Brief de chaque agent : objectif, fichiers, fichiers de convention à lire, tests ciblés à lancer, commits conventionnels avec attribution, et interdiction de pousser ou de fusionner dans la branche du travail.
- Pas de relecture par tâche en M. En L, seulement pour une tâche risquée : concurrence, verrou, sécurité, migration, données personnelles.

## 5. Relecture

La session a écrit le code : elle ne le relit pas elle-même, son contexte (plan, arbitrages, justifications) l'ancrerait sur ses propres choix. La relecture part dans un sous-agent à contexte neuf, à toutes les tailles.

- Une seule relecture de toute la branche contre `origin/main`, par un sous-agent lancé pour l'occasion.
- La session attend le retour du reviewer avant toute autre action : sous-agent lancé au premier plan, ou attente de sa notification de fin s'il tourne en arrière-plan. Rien de l'étape 6 ni des suivantes (documentation, test E2E, vérification, PR, rapport) ne commence pendant la relecture, et l'étape 5 ne se marque faite qu'une fois chaque point corrigé ou écarté.
- Son brief ne donne que la matière brute : le numéro de l'issue (ou la demande d'origine, telle quelle), la commande `git diff origin/main...HEAD` à lancer dans le worktree, les chemins de la spec ou du plan s'il y en a, les fichiers de `conventions` du sujet. Jamais de résumé de ce qui a été fait, de justification d'un choix ni d'avis sur ce qui serait solide ou fragile : le reviewer se fait son idée seul, depuis le code.
- Mission du reviewer : lancer le skill `code-review` au niveau `high` sur la branche contre `origin/main`, puis compléter avec ce que ce skill ne voit pas seul, les écarts à l'issue, à la spec et aux conventions. Si le skill ne peut pas tourner (indisponible, échec), il fait la même relecture lui-même : bugs, écarts, cas oubliés, tests manquants, et le signale dans son retour. Lecture seule : il ne modifie rien, ne commite pas, ne pousse pas, et le skill ne corrige rien (ni `--fix` ni `--comment`). Il rend une liste de points, chacun avec sa criticité (majeur, mineur), `fichier:ligne`, le défaut et un scénario concret qui le déclenche.
- La session principale corrige tous les points, mineurs compris, sans demander. Un point écarté l'est avec sa raison, reportée dans la PR.
- Après les corrections, seulement les tests touchés.

## 6. Documentation

Reporter les changements dans les fichiers de `conventions` du sujet (le fichier d'instructions racine seulement pour une règle ou un renvoi), la spec fonctionnelle et la documentation d'architecture s'il y en a, et tout ce que les conventions demandent de tenir à jour quand un sujet change (données personnelles, variables obligatoires en production…).

## 7. Test E2E

La fonctionnalité livrée s'essaie pour de vrai, comme le ferait un utilisateur, dans l'environnement du worktree, critère par critère. À toutes les tailles ; seule une livraison sans comportement observable à l'exécution (documentation seule, par exemple) saute l'étape, avec sa raison dans le suivi et le rapport.

**Test E2E désactivé** : à l'entrée de l'étape 7, que la livraison y arrive depuis l'étape 6 ou y reprenne, `deliver-config get --main .e2e` : la valeur du `.claude/deliver.json` du dépôt principal, comme la lit la boucle, jamais celle de la copie de la branche du worktree, qui peut être plus ancienne ou changée par la livraison elle-même. À `false` (le dépôt a désactivé le test E2E), la mise à jour du suivi qui ouvre l'étape 7 (celle qui clôt l'étape 6, en arrivant depuis l'étape 6) la marque sautée, avec pour raison « test E2E désactivé pour ce dépôt (`e2e: false`) », et rien de ce qui suit n'a lieu : aucun agent de test, aucune donnée préparée, aucun essai, aucun commentaire `<!-- deliver:e2e -->`. Avec ou sans `--auto`, reprises comprises (la clé se relit à chaque passage). La livraison passe à l'étape 8, où `deliver-run verify` ne change pas ; la PR et le rapport disent qu'aucun test E2E n'a été fait (étapes 9 et 10). À `true`, ou sans la clé, l'étape se déroule comme ci-dessous.

**Agent de test** : la session a écrit le code, elle ne l'essaie pas elle-même. Les données et les essais (points 2 et 3) partent dans un sous-agent à contexte neuf, choisi ainsi au début de l'étape :

- parmi les types d'agents que propose l'outil `Agent` dans la session (agents du dépôt, de l'utilisateur et des plugins), celui dont le nom ou la description dit qu'il fait des tests : test de bout en bout, E2E, recette, QA, essais d'acceptance, Playwright. S'il y en a plusieurs, celui qui parle d'essais de bout en bout ou d'acceptance plutôt que de tests unitaires ; à égalité, un agent du dépôt passe avant un agent de l'utilisateur, qui passe avant un agent de plugin ;
- aucun : `general-purpose`.

Le type retenu (ou « general-purpose, aucun agent de test trouvé ») va dans le suivi, le commentaire de test E2E et le rapport. Un agent retenu qui échoue (outils qui manquent pour atteindre l'environnement, refus, sortie sans tableau) est remplacé une fois par `general-purpose`, et le rapport le dit.

- Brief : seulement la matière brute : les critères (point 1), tels quels et dans leur ordre ; le chemin du worktree, son adresse ou la commande à essayer, le commit `<sha court>` à essayer ; les fichiers de `conventions` qui disent comment peupler la base et lancer l'environnement ; le chemin d'un dossier du scratchpad de la session pour le script de données et les captures ; si des captures de preuve sont attendues (point 3) ; et les règles des points 2 et 3 ci-dessous, plus celle des cas limites hors critère du point 1. Jamais de résumé du code, des choix faits ni de ce qui serait fragile : l'agent se fait son idée depuis l'application, comme un utilisateur.
- Mission : préparer les données (point 2), essayer chaque critère (point 3) et rendre, pour chaque critère, la procédure suivie, le résultat constaté, les chemins des captures avec ce que chacune montre s'il y en a, et la conformité (« Conforme », « Non conforme » avec l'écart, « Non testé » avec sa raison), plus les données créées (quoi, combien, par quel moyen) et le chemin du script de données. Il ne modifie ni le code ni les tests, ne commite pas, ne pousse pas ; seul le script de données s'écrit, dans le scratchpad. Un blocage (base injoignable, environnement arrêté) se rend tel quel, sans contournement.
- La session attend son retour (premier plan, ou notification de fin), relit les captures qu'il cite, puis traite les écarts (point 4). Chaque rejeu après correction part dans un nouvel agent du même type, avec le même brief réduit aux critères à rejouer et le commit corrigé, qui remet d'abord les données dans leur état de départ avec le script.

1. **Critères** : issue préparée, ses acceptance criteria, tous, dans leur ordre et tels quels. Sinon, les critères déduits au cadrage de l'issue ou de la demande, un par comportement attendu, chacun préfixé « déduit : ». Un critère déduit décrit un comportement que l'utilisateur voit, et sa portée s'arrête là : jamais l'ensemble des entrées possibles d'un réglage ou d'un format (« toute écriture JSON du réglage »). Ses cas limites sont ceux que l'issue ou la demande nomme, écrits dans le critère et essayés à chaque essai du critère. Pour tout critère, déduit ou non, l'agent de test peut essayer d'autres cas limites au premier passage, hors critère : un écart sur l'un d'eux ne change pas la conformité du critère, ne se corrige pas et n'ouvre aucun tour (point 4) ; il est cité dans la colonne « Résultat » et va dans le rapport, sous « Suites possibles ».
2. **Données** (par l'agent de test) : peupler la base de l'environnement du worktree (démarré à l'étape 1) avec tout ce qu'il faut pour utiliser la fonctionnalité et atteindre chaque critère, cas limites compris : comptes et rôles, enregistrements liés, états de départ, volumes. Par les moyens du projet que disent les conventions (seed, fixtures, script, API, client de la base), sinon par le code du projet (modèles, ORM). Jamais la base du dépôt principal, une base partagée ou de production, ni la base de test d'une suite qui tourne. Le script de données vit dans le scratchpad de la session, rejouable sans créer de doublon, et n'est commité que si les conventions le demandent. Aucun moyen d'atteindre la base de l'environnement du worktree (pas d'environnement, base injoignable, ni convention ni code pour l'écrire) : blocage réel. Les données restent en place après l'étape : elles servent aussi aux essais de l'humain (« Tester sur tes appareils »).
3. **Essais** (par l'agent de test) : chaque critère s'essaie de bout en bout par le chemin de l'utilisateur, sur le code commité : navigateur sans interface (Playwright) sur l'adresse du worktree pour une page, capture lue par l'agent puis par la session ; requête HTTP pour une API ; commande pour un outil en ligne de commande. **Captures de preuve**, seulement si la livraison change ce que l'utilisateur voit ou fait dans une interface (même règle que la maquette : l'UI change visiblement). Une refacto, un ajout côté serveur, une API, une tâche de fond ou un outil en ligne de commande n'en ont aucune, même si un critère s'essaie en passant par une page. Le brief dit à l'agent si des captures sont attendues. Quand elles le sont, chaque critère dont le résultat se voit dans l'interface a au moins une capture qui montre le résultat constaté, plus celles des étapes du parcours qui en font la preuve (formulaire rempli avant l'envoi, message affiché), prises sur le commit essayé et nommées `ac<n>-<étape>.png` dans le dossier du scratchpad donné par le brief. Un critère rejoué après correction garde les captures du rejeu, pas celles de l'écart. Sans capture, le résultat constaté (réponse, sortie, état relu dans la base), abrégé, va dans la colonne « Résultat ». Le résultat se constate (page affichée, réponse, état relu dans la base), il ne se déduit jamais du code, et un test automatisé ne remplace pas l'essai. Un critère qu'aucun essai ne peut atteindre dans l'environnement du worktree (service externe réel, délai de plusieurs jours…) est « Non testé », avec sa raison, et va sous « ce qui n'a pas été vérifié ».
4. **Écart** : les critères non conformes se corrigent sans demander, par la session, en **tours**. Un tour traite ensemble tous les écarts ouverts à son début : correction de chacun, un rejeu, une relecture des corrections. **Au plus 2 tours après le premier passage.** Ce compteur est propre à l'étape 7 (la comparaison visuelle de l'étape 8 a le sien) et repart de zéro à chaque nouveau passage de l'étape (reprise après une pause, retouche après la PR), mais pas pour un rejeu venu de l'étape 8, qui compte dans le plafond en cours.
   - Correction : pour chaque écart, d'abord un test automatisé qui le reproduit, constaté en échec, puis le code, les tests touchés et un commit `fix: …`.
   - Rejeu : les critères corrigés se rejouent, cas limites nommés compris, avec ceux des critères que les corrections touchent, sur des données remises dans leur état de départ, par un nouvel agent de test.
   - Relecture des corrections : la session a écrit ces corrections ; après le rejeu, celles du tour partent ensemble dans une relecture à contexte neuf, avec le brief et la mission de l'étape 5 mais sur les seuls commits du tour (`git diff <commit d'avant le tour>..HEAD`), plus la définition du point majeur ci-dessous, que le relecteur applique pour classer ses points. La session suit son classement.
   - Ce qui ouvre le tour suivant : un critère encore non conforme au rejeu, ou un point majeur de la relecture, c'est-à-dire un critère de l'issue ou de la demande non tenu, une régression, une perte de données ou un risque de sécurité. Rien d'autre. Un point mineur ne se corrige pas, ne se rejoue pas et ne se relit pas : il va dans le rapport, sous « Suites possibles ». Un point écarté l'est avec sa raison, reportée dans la PR.
   - Plafond : le tour 2 fini, aucun tour ne s'ouvre plus et l'étape se clôt. Ce qui reste ne se corrige pas : un critère encore non conforme au rejeu du tour 2, ou qu'un point majeur de sa relecture dit non tenu, garde « Non conforme » dans le tableau, jamais une PR qui le dit conforme ; lui et les points majeurs encore ouverts, de cette relecture ou d'une précédente que le tour 2 n'a pas réglés (régression, perte de données, risque de sécurité), vont dans la PR, dans le rapport et dans le suivi, sous « Défauts connus », un par ligne avec `fichier:ligne` s'il y en a un. Sans `--auto` aussi, l'étape se clôt ainsi, sans question : le tableau et les défauts connus vont dans la conversation avant la PR.
   - Le commentaire de suivi dit le tour en cours (voir « Suivi sur l'issue »).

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

## 8. Vérification finale

- `deliver-run verify` doit passer. Après un échec, corriger puis relancer `deliver-run verify`. Une correction qui touche un critère le fait rejouer comme à l'étape 7 (sauf test E2E désactivé, voir plus bas), dans un tour qui compte dans le plafond de l'étape 7 (note du suivi à l'étape 8 : « rejeu de AC1, tour 2/2 », et le nombre de tours du bloc « Test E2E » suit). Plafond déjà atteint (note : « rejeu de AC1, hors tour, plafond atteint ») : la correction reste (`verify` doit passer), les critères touchés se rejouent sans relecture des corrections, un écart à ce rejeu suit le plafond (« Non conforme », sous « Défauts connus »), et ces commits non relus vont dans la PR et le rapport, sous « ce qui n'a pas été vérifié », avec leur `sha court`.
- Chaque critère a sa ligne dans le tableau du test E2E ; un critère « Non testé » va sous « ce qui n'a pas été vérifié ». Test E2E désactivé (`e2e: false`) : pas de tableau, et aucune correction de l'étape 8 (`verify` ou visuelle) ne rejoue de critère ni ne lance d'agent de test ; « ce qui n'a pas été vérifié » dit qu'aucun critère n'a été essayé.
- `deliver-run e2e` si un parcours utilisateur change. Code 78 (non configurée) : le dire dans le rapport, sous « ce qui n'a pas été vérifié ».
- UI : captures des vraies pages, aux tailles et dans les conditions que demandent les conventions. La comparaison ne se fait pas dans la session, qui a conçu la maquette et écrit le code : elle part dans un sous-agent à contexte neuf. Son brief ne donne que les chemins des captures des vraies pages, ceux des captures validées de la maquette (sans maquette, en taille S : l'issue ou la demande d'origine, qui dit le résultat attendu) et les fichiers de conventions de design du projet, sans rien dire du code ni des choix faits. Il compare image contre image, en lecture seule, et rend la liste des écarts (page, taille, ce qui diffère). La session attend son retour avant de poursuivre (premier plan, ou notification de fin), corrige, refait les captures et relance un nouveau sous-agent, jusqu'à ce qu'il n'en signale plus, avec un plafond de même valeur qu'à l'étape 7 mais compté à part : au plus 2 tours « correction → nouvelles captures → nouvelle comparaison » après la première comparaison. Une correction visuelle relance `deliver-run verify` et rejoue les critères qu'elle touche, comme une correction de `verify`. La PR ne s'ouvre qu'après un retour sans écart ou la fin du tour 2 ; les écarts que rend encore la comparaison du tour 2 ne se corrigent pas et vont dans la PR et dans le rapport, sous « ce qui n'a pas été vérifié » ; un écart gardé exprès va dans la PR avec sa raison. Le commentaire de suivi dit le tour en cours.
- `git status` ne montre que les changements voulus, tous commités.

## 9. PR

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

## 10. Rapport

Court, en français :

- lien de la PR, dont les checks restent à valider sur GitHub avant la fusion ;
- taille retenue et ce qui a été livré ;
- tests lancés ;
- test E2E : bilan (conformes, corrigés, non conformes, non testés, tours faits), agent de test utilisé, lien du commentaire de test E2E (sans issue : le tableau), et les données préparées, restées dans l'environnement du worktree pour les essais ; test E2E désactivé : « aucun test E2E : désactivé pour ce dépôt (`e2e: false`) » ;
- décisions prises pour toi : chaque question tranchée sur sa recommandation au lieu d'être posée, chaque validation passée en `--auto` (plan, spec, maquette), chacune avec « si c'est faux : … » ;
- ce qui n'a pas été vérifié, dont les écarts visuels laissés par le plafond de l'étape 8, les corrections de `verify` non relues, et, test E2E désactivé, les critères, qu'aucun essai n'a constatés ;
- défauts connus, s'il y en a : les critères encore non conformes et les points majeurs que le plafond de tours de l'étape 7 laisse, chacun avec `fichier:ligne` ;
- suites possibles, s'il y en a : les points mineurs des relectures des corrections et les écarts sur des cas limites que l'issue ne demande pas (étape 7), laissés exprès, chacun en une ligne ;
- mémoire : les notes écrites, corrigées ou retirées (voir plus bas), ou « rien de nouveau » ;
- « Tester sur tes appareils » : les URLs de test, pour essayer en vrai avant de fusionner. Les obtenir dans le worktree par `deliver-run testUrls <chemins…>`, avec les pages que la livraison touche (`/`, `/admin`…). Recopier sa sortie telle quelle. Code 78 (non configurée) : pas de section « Tester sur tes appareils ».

Dernière ligne : « À toi de fusionner. », ou, s'il reste des défauts connus, « À toi de trancher les défauts connus avant de fusionner. » Ne rien fusionner.

Juste avant le rapport, sur une reprise après une PR prête : relire les commentaires arrivés depuis le début de la reprise et l'état de fusion de la PR ; un nouveau commentaire ou un nouveau conflit se traite avant le rapport (retour à l'étape qu'il demande), sinon la boucle ne le verrait plus, puisqu'elle ne compte que les commentaires postérieurs au dernier rapport.

**Mémoire des livraisons**, ensuite, une fois plus rien à traiter et avant d'écrire le rapport, à chaque livraison et à chaque retouche après la PR : noter ce que la session aurait voulu savoir avant de commencer, pour la suivante. Seulement ce qu'on ne peut pas relire ailleurs : un piège de l'outillage, une commande qui échoue et son contournement, une convention implicite que le code suit sans l'écrire, et, après une retouche demandée en revue, ce que le relecteur a dû signaler s'il le redemanderait sur une autre livraison. Jamais ce que disent déjà le code, les conventions, le README, l'issue ou la PR, ni le récit de la livraison : des pointeurs (`chemin:ligne`, `#N`, PR, commande), pas de copie. La plupart des livraisons n'apprennent rien de tel : alors rien ne s'écrit.

- Une note : un fichier du scratchpad de la session, première ligne le résumé (150 caractères au plus), puis le détail (1 500 octets au plus en tout) ; nom en minuscules et tirets, qui dit le sujet (`seed-efface-la-base`). `deliver-memory write <nom> <fichier>`.
- Une note de l'index sur le même sujet se réécrit sous son nom au lieu d'en créer une autre ; une note que la livraison a trouvée fausse se corrige de même, ou se retire (`deliver-memory remove <nom>`).
- Mémoire pleine (30 notes) : fusionner la leçon dans la note la plus proche, sinon s'en passer et le dire dans le rapport ; le tri (`/deliver:memory`, lancé aussi par la boucle) fait de la place.
- Un échec de `deliver-memory` se signale dans le rapport et ne bloque pas la livraison.

Puis, avec une issue : le commentaire de suivi une dernière fois (toutes les étapes closes, « Où j'en suis » : terminé, PR prête à fusionner, ou PR ouverte avec défauts connus) ; le commentaire de rapport, `gh issue comment N --body-file <fichier>`, corps qui commence par `<!-- deliver:done -->` puis donne le rapport entier ci-dessus (lien de la PR, checks à valider sur GitHub, taille et ce qui a été livré, tests lancés, test E2E, décisions prises pour toi, ce qui n'a pas été vérifié, défauts connus, suites possibles, mémoire, URLs de test), en Markdown ; une retouche après la PR ajoute un nouveau commentaire de rapport, jamais une modification de l'ancien ; `deliver-status N inReview`. Dans tous les cas, l'environnement du worktree reste démarré pour ces tests, jamais de `deliver-run stop` ici : le ménage de `/deliver:auto` (ou `deliver-clean`) le supprime avec le worktree quand l'issue passe dans la colonne du rôle `done` (sans issue : PR fusionnée ou fermée). Sans `--auto`, `ExitWorktree` avec `action: "keep"`.
