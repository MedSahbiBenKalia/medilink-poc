# Railway — dépannage

## Problème : un service sur Railway n'arrive pas à joindre le PC via Tailscale

### Symptômes

- Le PC joint le service Railway sans problème (`curl.exe 100.106.0.2:8095/` répond).
- Le service Railway n'arrive pas à joindre le PC (`100.106.0.1`, par exemple PostgreSQL sur 5432) :
  la connexion reste bloquée, puis expire. `/health` répond `Erreur interne` ou ne répond pas.
- Pourtant, dans le shell Railway, les commandes propres à Tailscale fonctionnent :
  `tailscale ping 100.106.0.1` répond, `tailscale nc 100.106.0.1 5432` se connecte.
- Mais une connexion ordinaire échoue :

```bash
timeout 5 bash -c '</dev/tcp/100.106.0.1/5432' && echo OPEN || echo CLOSED
# CLOSED
```

### Cause

Sur la machine Railway, `tailscaled` est lancé en mode **userspace-networking** :

```bash
ps aux | grep "[t]ailscaled"
# tailscaled --tun=userspace-networking --socks5-server=localhost:1055
```

Dans ce mode, Tailscale ne crée **aucune interface réseau** dans le système (`ip -br addr` ne montre pas `tailscale0`).
Le système ne connaît donc aucune route pour les adresses `100.x.x.x` : la connexion d'un programme ordinaire
(Node, `pg`, `bash`, `psql`) part vers Internet, où cette adresse privée ne mène nulle part, et reste bloquée.

Seuls les programmes qui parlent directement à `tailscaled` peuvent entrer dans le tunnel :

- la commande `tailscale` elle-même (`ping`, `nc`) ;
- le proxy SOCKS5 de `tailscaled` sur `localhost:1055` (les services Node ne l'utilisent pas).

Le sens inverse fonctionne : `tailscaled` reçoit la connexion venant du PC et la transmet à un port local.
C'est pourquoi le PC voit le service Railway, mais pas l'inverse.

### Vérifier le diagnostic

```bash
ip -br addr                      # pas de ligne tailscale0 => mode userspace
ps aux | grep "[t]ailscaled"     # --tun=userspace-networking
```

### Solution : redémarrer `tailscaled` en mode tun

Le conteneur Railway l'autorise. Vérifier d'abord (lecture seule) :

```bash
ls -l /dev/net/tun               # le fichier existe
id -u                            # 0 (root)
grep CapEff /proc/self/status    # 000001ffffffffff (toutes les capacités, dont net-admin)
```

Noter la commande d'origine pour pouvoir revenir en arrière :

```bash
ps aux | grep "[t]ailscaled" > /app/tailscaled-original.txt
```

Puis **une commande à la fois** (un bloc collé peut s'interrompre après `pkill`) :

```bash
sudo pkill tailscaled
```

```bash
sudo tailscaled --tun=tailscale0 > /app/tailscaled.log 2>&1 &
```

Attendre quelques secondes, puis vérifier :

```bash
tail -20 /app/tailscaled.log     # ... Switching ipn state Starting -> Running
tailscale status | head -5       # la machine garde 100.106.0.2, le PC apparaît
ip -br addr                      # tailscale0 ... 100.106.0.2/32
timeout 5 bash -c '</dev/tcp/100.106.0.1/5432' && echo OPEN || echo CLOSED
# OPEN
```

L'état de Tailscale est conservé sur le disque (aucun `--state` n'était passé à l'origine) : la machine garde son
adresse `100.106.0.2`. Ne pas lancer `tailscale up` si la machine ne demande pas de connexion : cela pourrait
l'enregistrer comme nouvel appareil avec une autre adresse.

Ensuite, les services utilisent directement l'adresse du PC dans leur `.env`, par exemple :

```
DB_HOST=100.106.0.1
```

Résultat attendu : `curl.exe 100.106.0.2:8095/health` depuis le PC répond `{"status":"UP","service":"facturation"}`.

### Revenir au mode d'origine

```bash
sudo pkill tailscaled
```

```bash
sudo tailscaled --tun=userspace-networking --socks5-server=localhost:1055 > /app/tailscaled.log 2>&1 &
```

### Limite : le réglage n'est pas permanent

Si la machine Railway redémarre, Railway relance `tailscaled` en mode userspace. Les connexions du service vers le PC
échouent de nouveau. Il faut refaire les deux commandes de la solution (`pkill`, puis `tailscaled --tun=tailscale0`)
et relancer les services. Une solution durable demanderait d'ajouter ce démarrage au script de lancement du service Railway.

### Prérequis côté PC

Pour que le PC accepte les connexions entrantes sur les ports MediLink (5432, etc.) depuis Tailscale, la règle de
pare-feu doit exister : bouton « Ouvrir les ports MediLink de ce PC » du panneau (règle `MediLink local (Tailscale)`).
