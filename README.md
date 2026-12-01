# PR Tools

**Les merge requests GitLab qui te concernent, dans un widget natif en haut à droite du Mac.**

PR Tools rassemble les demandes de review et les MR qui te sont assignées. Il peut aussi préparer une review ou traiter des retours avec GitHub Copilot CLI dans un worktree Git dédié.

## Démarrage rapide

**Prérequis** · macOS 14 ou ultérieur, Xcode 16 ou ultérieur avec Swift 6, et Git pour les traitements. Le mode démonstration fonctionne sans compte GitLab ou Copilot.

1. Clone ce dépôt et ouvre `PRTools.xcodeproj` dans Xcode.
2. Sélectionne le schéma **PRTools** et la destination **My Mac**, puis lance l’app avec **⌘R**.
3. Clique sur la capsule en haut à droite, sur l’icône **PR Tools** dans la barre des menus, ou utilise **⌃⇧M** pour ouvrir le panneau.
4. Pour essayer le parcours Terminal, clique sur **Chat** sur la MR de démonstration qui affiche **Question en attente**. Saisis une réponse fictive.

Tu peux choisir l’écran, régler l’opacité et changer le raccourci global dans **Réglages**. Si macOS refuse d’enregistrer le raccourci, les réglages affichent l’erreur et proposent **⌃⌥M** et **⌘⌃M** comme alternatives. Le chevron à gauche de la capsule et le menu permettent aussi d’ouvrir le panneau. Le bouton d’épingle garde le panneau ouvert par défaut. Un repli explicite avec le raccourci reste possible.

## Lire le panneau

Les sections **À relire** et **Mes MR** sont empilées. Chaque carte indique le projet, le numéro de la MR et son état. **↗** ouvre la MR dans GitLab.

| État | Couleur | Ce qu’il indique |
| --- | --- | --- |
| À faire | Ambre | Une review ou des retours demandent une intervention. |
| En cours | Bleu | Copilot travaille sur la MR. |
| Question en attente | Rouge | Copilot attend une réponse. Le bouton **Chat** est visible sur la carte et dans la capsule. |
| Retour envoyé | Vert sauge | Le reviewer a envoyé son retour et attend un correctif. |
| À toi de vérifier | Prune | Un correctif ou un résultat local est prêt à être vérifié. |
| En attente | Gris | Aucune action n’est attendue à ce stade. |

Le halo pulse autour du panneau et de la capsule. Il est rouge si une question est en attente, orange pour une nouvelle attribution, puis bleu pendant un traitement. Il reste fixe lorsque macOS est réglé sur **Réduire les animations**.

## Connecter GitLab et Copilot

1. Dans **Réglages → GitLab**, saisis l’adresse HTTPS de ton instance et un jeton GitLab de lecture disposant de la portée `read_api`. Clique sur **Enregistrer et connecter**.
2. Installe et authentifie [GitHub Copilot CLI](https://docs.github.com/en/copilot/how-tos/copilot-cli/install-copilot-cli) pour utiliser les traitements. Si l’app ne trouve pas l’exécutable, renseigne son chemin dans **Réglages → GitHub Copilot CLI**, puis clique sur **Vérifier la CLI**.
3. Associe chaque projet GitLab à son clone local. Le remote `origin` doit correspondre au projet. La récupération des révisions utilise les identifiants Git habituels de ce clone.
4. En mode **Manuel**, clique sur une carte pour lancer le traitement. Pour utiliser **Autopilot**, active-le dans l’en-tête et autorise son exécution sur les dépôts voulus dans les réglages.

| Rôle GitLab | Modèle | Travail préparé |
| --- | --- | --- |
| Reviewer | GPT‑6.1 Terra, effort `high` | Analyse la révision et prépare le compte rendu de review. |
| Assigné | GPT‑6.1 Sol, effort `medium` | Traite les discussions ouvertes, prépare les corrections et les réponses dans le worktree. |

Les modèles dépendent de la version de la CLI et du compte Copilot. La publication sur GitLab est manuelle. Les résultats se consultent depuis le menu contextuel de la carte. Pour un retour envoyé directement dans GitLab, **Marquer le retour comme envoyé** est également disponible dans ce menu.

## Confidentialité

- Le jeton GitLab est conservé dans le **Trousseau macOS**. Lorsque tu actives la connexion, PR Tools contacte l’instance GitLab configurée pour lire les MR et leurs discussions.
- Les chemins des clones, les préférences et l’état des traitements restent dans les données locales de l’app. Les comptes rendus, les scripts de reprise et les worktrees sont conservés dans le dossier utilisateur **Application Support → PR Tools → jobs**.
- Lors d’un traitement, GitHub Copilot CLI peut envoyer le prompt, les extraits de code et le contenu des discussions nécessaires à GitHub Copilot. Vérifie que le dépôt et ses données sont autorisés pour cet usage selon les règles de ton organisation.
- La démonstration utilise uniquement des MR fictives. Pour un rapport de bug, retire les titres de MR, chemins, identifiants et extraits de code internes avant de partager un journal.

## Développement

Le projet utilise **SwiftUI** pour l’interface et **AppKit** pour le panneau flottant. L’application n’a pas de dépendance Swift externe.

```sh
xcodebuild -project PRTools.xcodeproj -scheme PRTools -configuration Debug -destination 'platform=macOS' build
```

| Fichier | Responsabilité |
| --- | --- |
| `PRToolsApp.swift` | Barre des menus, panneau flottant et raccourci global |
| `WidgetView.swift` | Capsule, cartes et états du halo |
| `WidgetModel.swift` | Synchronisation MR, suivi local et file Autopilot |
| `GitLab.swift` | Client API et stockage du jeton dans le trousseau |
| `Execution.swift` | Worktrees, Copilot CLI et reprise dans Terminal |
