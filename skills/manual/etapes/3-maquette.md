# 3. Maquette (seulement si l'UI change visiblement)

Fichier de `/deliver:manual` (étape 3), lu à l'entrée de l'étape. Les règles permanentes et le mode `--auto` de `${CLAUDE_PLUGIN_ROOT}/skills/manual/SKILL.md` s'appliquent.

- Maquette dans un artifact (skills `artifact-design` et `frontend-design`).
- Une vue existante se maquette en recopiant la géométrie réelle de son code (styles et composants), puis en n'ajoutant que la différence. Réutiliser les composants et les briques de style existants au lieu d'en redessiner.
- Respecter les conventions de design du projet (fichiers de `conventions`) ; aucun texte qui énonce l'évidence.
- Rendre la maquette en local et vérifier la capture avant de la montrer. Itérer jusqu'à validation.
- En M et L, enregistrer les captures validées à côté de la spec ou du plan.

**Validation 2** : la maquette validée. Un petit visuel de taille S n'a pas d'artifact : une capture du résultat suffit dans le rapport. En `--auto` : maquette publiée en artifact, contrôlée sur sa capture, captures commitées à côté de la spec ou du plan, lien dans le commentaire de suivi et dans le rapport, puis on enchaîne sans attendre ; « Pause » seulement devant un blocage réel.
