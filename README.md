# kpi10 DNS

Petit utilitaire Windows qui met à jour automatiquement un DNS dynamique (DDNS) et vit discrètement dans la **zone de notification** (systray).

Écrit entièrement en **PowerShell + WinForms**, sans dépendance externe.

## Fonctionnement

- Vérifie l'IP WAN publique à intervalle réglable (via `https://api.ipify.org`).
- N'appelle le **lien de mise à jour DDNS** que lorsque l'IP a changé (ou sur demande).
- Icône personnalisée (`kpi10-dns.ico`) dans la zone de notification.
- Fenêtre de réglages pour saisir/modifier l'URL de mise à jour et l'intervalle.
- Option **« Démarrer avec Windows »** (clé `Run` de l'utilisateur courant).
- Journalisation dans `%LOCALAPPDATA%\kpi10DNS\log.txt`.
- Verrouillage optionnel du champ URL, protégé par mot de passe.

## Fichiers

| Fichier | Rôle |
|---|---|
| `kpi10-dns.ps1` | Application principale (systray + logique DDNS) |
| `demarrer-kpi10-dns.bat` | Lanceur en arrière-plan (sans fenêtre console) |
| `demarrer-kpi10-dns.vbs` | Lanceur 100 % invisible (aucun flash de fenêtre) |
| `kpi10-dns.ico` | Icône de l'application |

## Utilisation

1. Double-cliquer sur `demarrer-kpi10-dns.vbs` (recommandé, aucune fenêtre visible).
2. Au premier lancement, la fenêtre de réglages s'ouvre : coller l'**URL de mise à jour DDNS** de votre fournisseur.
3. Régler l'intervalle de vérification (5 à 3600 secondes) et, au besoin, cocher **« Démarrer avec Windows »**.

Menu (clic droit sur l'icône) :

- **Paramètres…** — modifier l'URL, l'intervalle, l'autodémarrage
- **Vérifier maintenant** — force une vérification immédiate de l'IP
- **Forcer la mise à jour maintenant** — rappelle le lien même si l'IP n'a pas changé
- **Ouvrir le journal** — affiche `log.txt`
- **Quitter**

## Configuration

Le fichier de configuration et le journal sont stockés dans :

```
%LOCALAPPDATA%\kpi10DNS\
├── config.json   (URL, intervalle, dernière IP, état de verrouillage)
└── log.txt       (journal des vérifications et mises à jour)
```

## Prérequis

- Windows 10 / 11
- PowerShell 5.1+ (inclus avec Windows)

## Licence

Usage interne kpi10.
