# Jeton restreint et bac à sable pour les sessions de livraison (#18)

Taille M. Exécuté par `/deliver:manual --auto #18`, sans validation humaine : chaque choix ci-dessous est repris dans « Decisions taken for you » de la PR.

## Constat

- Une session de livraison tourne sous le même utilisateur système que l'humain : tout ce qu'il peut lire, elle peut le lire (`~/.config/gh/hosts.yml`, trousseau, clés `~/.ssh`, `gh auth token`). Un jeton restreint passé par `GH_TOKEN` ne suffit donc pas : une session détournée fait `env -u GH_TOKEN gh api …` et retrouve le jeton complet.
- Un jeton GitHub qui peut pousser (droit `Contents: write`, ou scope `repo`) peut aussi fusionner une PR (`PUT /pulls/N/merge`), pousser sur `main` et supprimer une branche distante. Aucune portée de jeton ne l'empêche : seules les règles du dépôt (rulesets) l'empêchent, et elles ne s'appliquent pas à qui peut les contourner (un administrateur, et donc tout jeton de l'administrateur).
- Un proxy local qui garde le jeton n'est pas plus sûr tant que la session peut lire les fichiers du proxy (même utilisateur) ; il demanderait en plus un serveur HTTP ou un relais de commandes, hors de la règle « shell seulement, sans dépendance ajoutée ».

## Ce qui change

Trois verrous, chacun nécessaire :

1. **Identité restreinte** (côté GitHub) : les sessions agissent avec le jeton d'un compte machine, collaborateur du dépôt avec le rôle `Write` (jamais `Maintain` ni `Admin`) et membre du board. Il ne peut pas changer les réglages du dépôt.
2. **Règles du dépôt** (côté GitHub) : un ruleset sur la branche par défaut (PR obligatoire, une approbation, approbation de la dernière poussée, poussée forcée et suppression interdites) et un ruleset sur toutes les branches (suppression interdite), contournables seulement par le rôle administrateur, que le compte machine n'a pas. Le compte machine ne peut pas approuver sa propre PR : il ne peut pas fusionner.
3. **Bac à sable** (côté machine) : les sessions de livraison tournent avec le bac à sable de Claude Code, qui leur refuse la lecture des identifiants de l'humain (`~/.config/gh`, `~/.ssh`, `~/.git-credentials`), sans échappatoire (`allowUnsandboxedCommands: false`).

Dans le plugin :

- `.claude/deliver.local.json` accepte une clé `session` (locale seulement : secrets et bac à sable dépendent de la machine) :
  - `session.tokenCommand` : ligne de shell dont la première ligne de sortie est le jeton des sessions de livraison (`cat ~/.config/deliver/token`, `pass show deliver-bot`…) ;
  - `session.settings` : réglages Claude Code (objet) appliqués aux seules sessions de livraison, pour le bac à sable.
- `deliver-tick`, quand `session` est réglée, écrit à chaque lancement ou reprise `<git-common-dir>/deliver-session/settings.json` (dossier `700`, fichier `600`) : `session.settings`, plus, avec `tokenCommand`, un bloc `env` qui donne `GH_TOKEN` et force `git` à passer par HTTPS avec `gh auth git-credential` (variables `GIT_CONFIG_*`). La session reçoit `--settings <ce fichier>` : le jeton ne passe jamais dans les arguments d'un processus. Un `tokenCommand` en échec ou vide arrête le passage avant tout lancement ou arrêt de session.
- Sans clé `session`, rien ne change.
- `deliver-config show` donne l'origine `local` aux valeurs de `session`.
- `/deliver:setup` gagne une étape « Sessions de livraison » : compte machine, jeton, rulesets, réglages proposés, et un essai qui vérifie que la session n'a ni le jeton de l'humain ni ses fichiers.
- `docs/design.md` gagne le modèle de menace ; `README.md` documente la clé `session`.

Hors périmètre : un proxy local, la création du compte machine et des rulesets par le plugin (ce sont des réglages du dépôt, qu'une session ne doit justement pas pouvoir faire), les sessions lancées à la main par l'humain.

## Étapes

1. Configuration : validation de `session` dans les réglages locaux, fusion dans la configuration effective, origine dans `show`. Tests dans `tests/config_test.sh`.
2. Lancement : `session_settings` dans `deliver-tick` (écriture du fichier, `--settings`, échec du `tokenCommand`). Tests dans `tests/tick_test.sh`.
3. Setup et documentation : `skills/setup/SKILL.md`, `README.md`, `docs/design.md`.
