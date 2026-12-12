# 10. Rapport

Fichier de `/deliver:manual` (étape 10), lu à l'entrée de l'étape. Les règles permanentes et le mode `--auto` de `${CLAUDE_PLUGIN_ROOT}/skills/manual/SKILL.md` s'appliquent.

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
