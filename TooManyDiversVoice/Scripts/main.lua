--------------------------------------------------------------------------------
-- Too Many Divers - Voice : vocal de proximite pour plus de 4 joueurs.
--
-- Fonctionnement
--   Chaque voix distante est jouee sur un "canal" : un event FMOD (le son en 3D)
--   et un VCA FMOD (son volume). Le jeu prend ces canaux dans la liste
--   UWEVoiceChatWorldSubsystem.ActiveChatAssets, ou il n'en met que 3
--   (player_01, player_03, player_04). Ses fichiers audio en contiennent 8
--   (player_00 a player_07) : le mod ajoute ceux qui manquent.
--
--   Chaque PC joue les voix des autres lui-meme : tous les joueurs ont besoin du mod.
--------------------------------------------------------------------------------


-- ============================================================================
-- CONSTANTES
-- ============================================================================

local PREFIXE_LOG = "[TooManyDiversVoice]"

local CHEMIN_CLASSE_VOCAL = "/Script/UWEVoiceChat.UWEVoiceChatWorldSubsystem"
local NOM_CLASSE_VOCAL = "UWEVoiceChatWorldSubsystem"

-- Nombre de canaux presents dans les fichiers audio du jeu (player_00 a player_07).
local NOMBRE_CANAUX_DANS_LE_JEU = 8

-- Un canal par joueur distant : on ajoute 1 pour compter le joueur local.
local JOUEURS_AVEC_VOCAL_MINIMUM = 4
local JOUEURS_AVEC_VOCAL_MAXIMUM = NOMBRE_CANAUX_DANS_LE_JEU + 1

local CHEMIN_CONFIG_DEPUIS_SCRIPTS = "\\..\\config\\settings.json"

-- Variable globale qui marque le mod comme deja charge (UE4SS peut relancer le script).
local MARQUE_DEJA_CHARGE = "__SN2_TOO_MANY_DIVERS_VOICE_INITIALIZED"

-- Le jeu remplit la liste des canaux un peu apres la creation du subsystem :
-- on la surveille toutes les DELAI_ENTRE_ESSAIS_MS, au plus NOMBRE_ESSAIS_MAXIMUM fois (2 min).
local DELAI_ENTRE_ESSAIS_MS = 500
local NOMBRE_ESSAIS_MAXIMUM = 240

-- Agrandir la liste deplace ses elements en memoire : on prefere le faire avant que le
-- jeu ait attribue un canal a un joueur. Passe ce nombre d'essais, on le fait quand meme.
local ESSAIS_AVANT_DE_FORCER = 6

-- Valeurs de retour de completer_canaux, pour dire s'il faut la rappeler plus tard.
local TERMINE = true
local A_REESSAYER = false

---@class Reglages
---@field Enabled boolean Ajouter ou non les canaux manquants
---@field MaxVoicePlayers integer Nombre de joueurs qui doivent s'entendre

---@type Reglages
local reglages = {
    Enabled = true,
    MaxVoicePlayers = JOUEURS_AVEC_VOCAL_MAXIMUM,
}


-- ============================================================================
-- PROTECTION CONTRE UN DOUBLE CHARGEMENT
-- ============================================================================

-- Sans cette garde, un rechargement des mods abonnerait le mod une deuxieme fois
-- et les canaux seraient ajoutes deux fois.
if rawget(_G, MARQUE_DEJA_CHARGE) then
    return
end
_G[MARQUE_DEJA_CHARGE] = true


-- ============================================================================
-- LOG
-- ============================================================================

--- Ecrit un message dans le log de UE4SS, precede du nom du mod.
---@param modele string Texte avec des codes % (comme string.format)
---@param ... any Valeurs a inserer dans le modele
local function log(modele, ...)
    local message = string.format(modele, ...)
    print(string.format("%s %s\n", PREFIXE_LOG, message))
end

--- Previent qu'un reglage de la config est invalide et que sa valeur par defaut est gardee.
---@param nom_reglage string Nom du reglage dans settings.json
local function avertir_reglage_invalide(nom_reglage)
    log("Invalid %s in config/settings.json, using default (%s)",
        nom_reglage, tostring(reglages[nom_reglage]))
end


-- ============================================================================
-- CONFIGURATION
-- ============================================================================

--- Renvoie le contenu de config/settings.json.
---@return string|nil contenu Le texte du fichier, ou nil s'il est introuvable
local function lire_fichier_config()
    -- source vaut "@chemin/du/mod/Scripts/main.lua" : on retire "@" et le nom du fichier.
    local source = debug.getinfo(1, "S").source
    local dossier_scripts = source:match("^@?(.+)[/\\][^/\\]+$")
    if dossier_scripts == nil then
        return nil
    end

    local fichier = io.open(dossier_scripts .. CHEMIN_CONFIG_DEPUIS_SCRIPTS, "r")
    if fichier == nil then
        return nil
    end

    local contenu = fichier:read("*a")
    fichier:close()
    return contenu
end

--- Lit le reglage Enabled ("true" ou "false") et le range dans reglages.
---@param contenu_config string Texte de settings.json
local function lire_reglage_enabled(contenu_config)
    local texte_valeur = contenu_config:match('"Enabled"%s*:%s*(%a+)')
    if texte_valeur == nil then
        return
    end

    if texte_valeur == "true" then
        reglages.Enabled = true
    elseif texte_valeur == "false" then
        reglages.Enabled = false
    else
        avertir_reglage_invalide("Enabled")
    end
end

--- Lit le reglage MaxVoicePlayers et le range dans reglages s'il est dans la plage autorisee.
---@param contenu_config string Texte de settings.json
local function lire_reglage_max_voice_players(contenu_config)
    local texte_valeur = contenu_config:match('"MaxVoicePlayers"%s*:%s*(%d+)')
    if texte_valeur == nil then
        return
    end

    local nombre_joueurs = tonumber(texte_valeur)
    local est_dans_la_plage = nombre_joueurs >= JOUEURS_AVEC_VOCAL_MINIMUM
        and nombre_joueurs <= JOUEURS_AVEC_VOCAL_MAXIMUM
    if est_dans_la_plage then
        reglages.MaxVoicePlayers = nombre_joueurs
    else
        avertir_reglage_invalide("MaxVoicePlayers")
    end
end

--- Remplit reglages depuis settings.json. Un reglage absent garde sa valeur par defaut.
local function charger_reglages()
    local contenu_config = lire_fichier_config()
    if contenu_config == nil then
        return
    end
    lire_reglage_enabled(contenu_config)
    lire_reglage_max_voice_players(contenu_config)
end

charger_reglages()


-- ============================================================================
-- OUTILS POUR LES OBJETS DU JEU
-- ============================================================================

--- Indique si un objet existe encore dans le jeu.
---@param objet any Objet UE4SS (ou nil)
---@return boolean
local function est_valide(objet)
    if objet == nil then
        return false
    end
    -- pcall car IsValid peut planter sur un objet deja detruit par le jeu.
    local appel_reussi, valide = pcall(function()
        return objet:IsValid()
    end)
    return appel_reussi and valide == true
end

--- Renvoie le nombre d'elements d'une liste du jeu (TArray).
---@param liste any TArray UE4SS
---@return integer nombre Le nombre d'elements, ou -1 si la liste est illisible
local function nombre_elements(liste)
    local appel_reussi, nombre = pcall(function()
        return liste:GetArrayNum()
    end)
    if appel_reussi then
        return nombre
    end
    return -1
end

--- Renvoie le nom complet d'un objet, par exemple
--- "FMODEvent /Game/FMOD/Events/.../proximity_chat_voice_player_01.proximity_chat_voice_player_01".
---@param objet any Objet UE4SS
---@return string nom Le nom, ou "?" si l'objet est illisible
local function nom_complet(objet)
    local appel_reussi, nom = pcall(function()
        return objet:GetFullName()
    end)
    if appel_reussi then
        return tostring(nom)
    end
    return "?"
end

--- Renvoie le chemin d'un objet, c'est-a-dire son nom complet sans le nom de sa classe.
---@param nom_complet_objet string Exemple : "FMODEvent /Game/.../player_01.player_01"
---@return string chemin Exemple : "/Game/.../player_01.player_01"
local function extraire_chemin(nom_complet_objet)
    local chemin = nom_complet_objet:match("^%S+%s+(.+)$")
    if chemin == nil then
        return nom_complet_objet
    end
    return chemin
end

--- Renvoie le chemin d'un canal, construit a partir du chemin d'un autre canal.
---@param chemin_modele string Chemin qui contient "player_XX"
---@param numero_canal integer Entre 0 et NOMBRE_CANAUX_DANS_LE_JEU - 1
---@return string chemin Le meme chemin avec "player_XX" remplace par le numero voulu
local function construire_chemin_canal(chemin_modele, numero_canal)
    local nouveau_suffixe = string.format("player_%02d", numero_canal)
    local chemin = chemin_modele:gsub("player_%d%d", nouveau_suffixe)
    return chemin
end

--- Renvoie l'objet du jeu a ce chemin, en le chargeant s'il ne l'est pas encore.
---@param chemin string Chemin de l'objet
---@return any|nil objet L'objet UE4SS, ou nil s'il est introuvable
local function trouver_ou_charger(chemin)
    local recherche_reussie, objet = pcall(function()
        return StaticFindObject(chemin)
    end)
    if recherche_reussie and est_valide(objet) then
        return objet
    end

    local chargement_reussi, objet_charge = pcall(function()
        return LoadAsset(chemin)
    end)
    if chargement_reussi and est_valide(objet_charge) then
        return objet_charge
    end

    -- LoadAsset ne renvoie pas toujours l'objet : on le recherche une fois charge.
    local nouvelle_recherche_reussie, objet_trouve = pcall(function()
        return StaticFindObject(chemin)
    end)
    if nouvelle_recherche_reussie and est_valide(objet_trouve) then
        return objet_trouve
    end

    return nil
end


-- ============================================================================
-- INVENTAIRE DES CANAUX DEJA PRESENTS
-- ============================================================================

---@class InventaireCanaux
---@field numeros_presents table<integer, boolean> Numeros de canaux deja dans la liste
---@field nombre_attribues integer Canaux deja attribues a un joueur
---@field chemin_modele_event string|nil Chemin d'un event, pour construire les autres
---@field chemin_modele_vca string|nil Chemin d'un VCA, pour construire les autres

--- Lit un champ d'un canal sans planter si le canal est illisible.
---@param canal any Element de ActiveChatAssets
---@param champ string Nom du champ
---@return any|nil valeur
local function lire_champ_canal(canal, champ)
    local lecture_reussie, valeur = pcall(function()
        return canal[champ]
    end)
    if lecture_reussie then
        return valeur
    end
    return nil
end

--- Note dans l'inventaire ce que contient un canal.
---@param inventaire InventaireCanaux
---@param canal any Element de ActiveChatAssets
local function inventorier_canal(inventaire, canal)
    if lire_champ_canal(canal, "bAssigned") then
        inventaire.nombre_attribues = inventaire.nombre_attribues + 1
    end

    local nom_event = nom_complet(lire_champ_canal(canal, "FMODEvent"))
    local numero_canal = tonumber(nom_event:match("player_(%d%d)"))
    if numero_canal ~= nil then
        inventaire.numeros_presents[numero_canal] = true
        if inventaire.chemin_modele_event == nil then
            inventaire.chemin_modele_event = extraire_chemin(nom_event)
        end
    end

    local nom_vca = nom_complet(lire_champ_canal(canal, "FMODVCA"))
    if inventaire.chemin_modele_vca == nil and nom_vca:match("player_%d%d") then
        inventaire.chemin_modele_vca = extraire_chemin(nom_vca)
    end
end

--- Fait l'inventaire des canaux deja presents dans la liste.
---@param canaux any TArray UE4SS (ActiveChatAssets)
---@return InventaireCanaux
local function inventorier_canaux(canaux)
    ---@type InventaireCanaux
    local inventaire = {
        numeros_presents = {},
        nombre_attribues = 0,
        chemin_modele_event = nil,
        chemin_modele_vca = nil,
    }
    canaux:ForEach(function(_, element)
        inventorier_canal(inventaire, element:get())
    end)
    return inventaire
end


-- ============================================================================
-- AJOUT DES CANAUX MANQUANTS
-- ============================================================================

--- Verifie que la case de la liste contient bien l'event attendu.
---@param canaux any TArray UE4SS
---@param position integer Position de la case (commence a 1)
---@param event_attendu any Objet FMODEvent
---@return boolean
local function case_contient_event(canaux, position, event_attendu)
    local lecture_reussie, nom_event_dans_la_case = pcall(function()
        return nom_complet(canaux[position].FMODEvent)
    end)
    if not lecture_reussie or nom_event_dans_la_case == "?" then
        return false
    end
    local chemin_attendu = extraire_chemin(nom_complet(event_attendu))
    return nom_event_dans_la_case:find(chemin_attendu, 1, true) ~= nil
end

--- Ajoute un canal libre a la fin de la liste.
---@param canaux any TArray UE4SS (ActiveChatAssets)
---@param event any Objet FMODEvent du canal
---@param vca any Objet FMODVCA du canal
---@return boolean ajoute true si le canal est bien dans la liste
local function ajouter_canal(canaux, event, vca)
    local position = canaux:GetArrayNum() + 1

    -- Methode 1 : ecrire toute la case d'un coup.
    local ecriture_reussie = pcall(function()
        canaux[position] = {
            bAssigned = false,
            AssignedPlayer = "",
            PrettyName = "",
            FMODEvent = event,
            FMODVCA = vca,
        }
    end)

    -- Methode 2 : lire une case apres la fin agrandit la liste (case remplie de zeros),
    -- puis on remplit les champs un par un.
    local case_creee = ecriture_reussie and canaux:GetArrayNum() >= position
    if not case_creee then
        ecriture_reussie = pcall(function()
            local case = canaux[position]
            case.FMODEvent = event
            case.FMODVCA = vca
        end)
    end

    if not ecriture_reussie then
        return false
    end
    return case_contient_event(canaux, position, event)
end

--- Ajoute les canaux manquants jusqu'a en avoir nombre_voulu.
---@param canaux any TArray UE4SS (ActiveChatAssets)
---@param inventaire InventaireCanaux
---@param nombre_voulu integer
local function ajouter_canaux_manquants(canaux, inventaire, nombre_voulu)
    local nombre_avant = nombre_elements(canaux)
    local nombre_actuel = nombre_avant

    for numero_canal = 0, NOMBRE_CANAUX_DANS_LE_JEU - 1 do
        if nombre_actuel >= nombre_voulu then
            break
        end

        if not inventaire.numeros_presents[numero_canal] then
            local event = trouver_ou_charger(construire_chemin_canal(inventaire.chemin_modele_event, numero_canal))
            local vca = trouver_ou_charger(construire_chemin_canal(inventaire.chemin_modele_vca, numero_canal))

            if event == nil or vca == nil then
                log("Voice pool: slot %02d missing (event=%s vca=%s)",
                    numero_canal, tostring(event ~= nil), tostring(vca ~= nil))
            elseif ajouter_canal(canaux, event, vca) then
                nombre_actuel = nombre_elements(canaux)
            else
                -- Si un ajout echoue, les suivants echoueront aussi : on s'arrete.
                log("Voice pool: failed to add slot %02d", numero_canal)
                break
            end
        end
    end

    log("Voice pool: %d -> %d slots (voice for up to %d players)",
        nombre_avant, nombre_actuel, nombre_actuel + 1)
end

--- Complete la liste des canaux du subsystem vocal selon les reglages.
---@param subsystem_vocal any Objet UWEVoiceChatWorldSubsystem
---@param numero_essai integer Numero de l'essai (commence a 1)
---@return boolean termine TERMINE, ou A_REESSAYER s'il faut rappeler la fonction plus tard
local function completer_canaux(subsystem_vocal, numero_essai)
    local canaux = subsystem_vocal.ActiveChatAssets
    local nombre_canaux = nombre_elements(canaux)

    local liste_pas_encore_remplie = nombre_canaux <= 0
    if liste_pas_encore_remplie then
        return A_REESSAYER
    end

    if not reglages.Enabled then
        log("Voice pool: extra slots disabled in settings (%d slots)", nombre_canaux)
        return TERMINE
    end

    local nombre_canaux_voulus = reglages.MaxVoicePlayers - 1
    if nombre_canaux >= nombre_canaux_voulus then
        return TERMINE
    end

    local inventaire = inventorier_canaux(canaux)

    local canaux_deja_utilises = inventaire.nombre_attribues > 0
    if canaux_deja_utilises and numero_essai < ESSAIS_AVANT_DE_FORCER then
        return A_REESSAYER
    end

    local modeles_trouves = inventaire.chemin_modele_event ~= nil and inventaire.chemin_modele_vca ~= nil
    if not modeles_trouves then
        log("Voice pool: unexpected FMOD asset names, not expanding (%d slots)", nombre_canaux)
        return TERMINE
    end

    ajouter_canaux_manquants(canaux, inventaire, nombre_canaux_voulus)
    return TERMINE
end


-- ============================================================================
-- SURVEILLANCE DU SUBSYSTEM VOCAL
-- ============================================================================

--- Appelle completer_canaux apres DELAI_ENTRE_ESSAIS_MS, et recommence tant qu'elle
--- demande de reessayer (au plus NOMBRE_ESSAIS_MAXIMUM fois).
---@param subsystem_vocal any Objet UWEVoiceChatWorldSubsystem
---@param numero_essai integer Numero de l'essai (commence a 1)
local function surveiller_canaux(subsystem_vocal, numero_essai)
    ExecuteWithDelay(DELAI_ENTRE_ESSAIS_MS, function()
        ExecuteInGameThread(function()
            local appel_reussi, resultat = pcall(function()
                -- Subsystem detruit (retour au menu) : plus rien a faire.
                if not est_valide(subsystem_vocal) then
                    return TERMINE
                end
                return completer_canaux(subsystem_vocal, numero_essai)
            end)

            if not appel_reussi then
                log("Voice pool: error: %s", tostring(resultat))
                return
            end

            local doit_reessayer = resultat == A_REESSAYER and numero_essai < NOMBRE_ESSAIS_MAXIMUM
            if doit_reessayer then
                surveiller_canaux(subsystem_vocal, numero_essai + 1)
            end
        end)
    end)
end


-- ============================================================================
-- DEMARRAGE
-- ============================================================================

local function demarrer()
    -- Le subsystem vocal est recree a chaque chargement de partie.
    local abonnement_reussi, erreur = pcall(function()
        NotifyOnNewObject(CHEMIN_CLASSE_VOCAL, function(subsystem_vocal)
            surveiller_canaux(subsystem_vocal, 1)
        end)
    end)
    if not abonnement_reussi then
        log("Failed to arm NotifyOnNewObject for %s: %s", NOM_CLASSE_VOCAL, tostring(erreur))
        return
    end

    -- Subsystem deja cree avant le chargement du mod (rechargement des mods en partie).
    local recherche_reussie, subsystem_existant = pcall(function()
        return FindFirstOf(NOM_CLASSE_VOCAL)
    end)
    if recherche_reussie and est_valide(subsystem_existant) then
        surveiller_canaux(subsystem_existant, 1)
    end

    log("Loaded. Enabled = %s, voice for up to %d players",
        tostring(reglages.Enabled), reglages.MaxVoicePlayers)
end

ExecuteInGameThread(demarrer)
