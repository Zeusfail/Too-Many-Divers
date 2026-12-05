--------------------------------------------------------------------------------
-- Too Many Divers : releve la limite de joueurs d'une session (4 par defaut).
--
-- Fonctionnement
--   Le jeu stocke la limite de joueurs dans 4 classes (voir CLASSES_A_MODIFIER).
--   Pour chacune, le mod modifie :
--     1. le CDO : l'objet modele dont chaque nouvel objet copie les valeurs ;
--     2. les objets deja crees au demarrage ;
--     3. chaque nouvel objet, des sa creation (NotifyOnNewObject).
--------------------------------------------------------------------------------


-- ============================================================================
-- CONSTANTES
-- ============================================================================

local PREFIXE_LOG = "[TooManyDivers]"

local MAX_JOUEURS_PAR_DEFAUT = 16
local MAX_JOUEURS_MINIMUM = 4
local MAX_JOUEURS_MAXIMUM = 64

local CHEMIN_CONFIG_DEPUIS_SCRIPTS = "\\..\\config\\settings.json"

-- Variable globale qui marque le mod comme deja charge (UE4SS peut relancer le script).
local MARQUE_DEJA_CHARGE = "__SN2_MORE_PLAYERS_INITIALIZED"

-- Certains CDO ne sont pas encore prets au premier passage : on reessaie apres ce delai.
local DELAI_AVANT_NOUVEL_ESSAI_MS = 1000

---@class ClasseAModifier
---@field nom string Nom court de la classe (pour FindAllOf et les logs)
---@field chemin string Chemin complet de la classe (pour NotifyOnNewObject)
---@field chemin_cdo string Chemin du CDO de la classe (pour StaticFindObject)
---@field champs string[] Champs qui contiennent la limite de joueurs
---@field remodifier_au_tick_suivant boolean Le jeu remplit-il l'objet juste apres sa creation ?

---@type ClasseAModifier[]
local CLASSES_A_MODIFIER = {
    {
        nom = "SN2GameSession",
        chemin = "/Script/Subnautica2.SN2GameSession",
        chemin_cdo = "/Script/Subnautica2.Default__SN2GameSession",
        champs = { "MaxPlayers" },
        remodifier_au_tick_suivant = false,
    },
    {
        nom = "UWEOnlineSessionSubsystem",
        chemin = "/Script/UWESonar.UWEOnlineSessionSubsystem",
        chemin_cdo = "/Script/UWESonar.Default__UWEOnlineSessionSubsystem",
        champs = { "MaxSessionPlayerCount" },
        remodifier_au_tick_suivant = false,
    },
    {
        -- MaxPlayerCount vient de la classe parente UCommonSession_HostSessionRequest.
        -- Le jeu cree cette requete en C++ (un RegisterHook sur HostSessionAsync ne se
        -- declenche jamais) et la remplit juste apres : on la remodifie au tick suivant.
        nom = "UWEHostSessionRequest",
        chemin = "/Script/UWESonar.UWEHostSessionRequest",
        chemin_cdo = "/Script/UWESonar.Default__UWEHostSessionRequest",
        champs = { "MaxPlayerCount" },
        remodifier_au_tick_suivant = true,
    },
    {
        nom = "GameSession",
        chemin = "/Script/Engine.GameSession",
        chemin_cdo = "/Script/Engine.Default__GameSession",
        champs = { "MaxPlayers" },
        remodifier_au_tick_suivant = false,
    },
}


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

-- Cles des avertissements deja ecrits, pour ne pas remplir le log a chaque nouvel essai.
local avertissements_deja_ecrits = {}

--- Ecrit un avertissement dans le log, une seule fois par cle.
---@param cle string Identifiant unique de l'avertissement
---@param modele string Texte avec des codes %
---@param ... any Valeurs a inserer dans le modele
local function avertir_une_seule_fois(cle, modele, ...)
    if avertissements_deja_ecrits[cle] then
        return
    end
    avertissements_deja_ecrits[cle] = true
    log(modele, ...)
end


-- ============================================================================
-- CONFIGURATION
-- ============================================================================

--- Renvoie le dossier Scripts du mod, deduit du chemin de ce fichier.
---@return string|nil dossier Le dossier, ou nil s'il est introuvable
local function trouver_dossier_scripts()
    -- source vaut "@chemin/du/mod/Scripts/main.lua" : on retire "@" et le nom du fichier.
    local source = debug.getinfo(1, "S").source
    return source:match("^@?(.+)[/\\][^/\\]+$")
end

--- Renvoie le contenu de config/settings.json.
---@return string|nil contenu Le texte du fichier, ou nil s'il est introuvable
local function lire_fichier_config()
    local dossier_scripts = trouver_dossier_scripts()
    if dossier_scripts == nil then
        log("Could not resolve config path, using defaults")
        return nil
    end

    local fichier = io.open(dossier_scripts .. CHEMIN_CONFIG_DEPUIS_SCRIPTS, "r")
    if fichier == nil then
        log("config/settings.json not found, using defaults")
        return nil
    end

    local contenu = fichier:read("*a")
    fichier:close()
    return contenu
end

--- Renvoie la limite de joueurs a appliquer, lue dans la config.
---@param contenu_config string|nil Texte de settings.json
---@return integer max_joueurs MaxPlayers s'il est valide, sinon la valeur par defaut
local function lire_max_joueurs(contenu_config)
    if contenu_config == nil then
        return MAX_JOUEURS_PAR_DEFAUT
    end

    local texte_valeur = contenu_config:match('"MaxPlayers"%s*:%s*(%d+)')
    if texte_valeur == nil then
        log("MaxPlayers missing from config, using default (%d)", MAX_JOUEURS_PAR_DEFAUT)
        return MAX_JOUEURS_PAR_DEFAUT
    end

    local valeur = tonumber(texte_valeur)
    local est_dans_la_plage = valeur >= MAX_JOUEURS_MINIMUM and valeur <= MAX_JOUEURS_MAXIMUM
    if not est_dans_la_plage then
        log("MaxPlayers=%d out of range [%d-%d], using default (%d)",
            valeur, MAX_JOUEURS_MINIMUM, MAX_JOUEURS_MAXIMUM, MAX_JOUEURS_PAR_DEFAUT)
        return MAX_JOUEURS_PAR_DEFAUT
    end

    return valeur
end

local max_joueurs = lire_max_joueurs(lire_fichier_config())


-- ============================================================================
-- PROTECTION CONTRE UN DOUBLE CHARGEMENT
-- ============================================================================

-- Sans cette garde, un rechargement des mods abonnerait le mod une deuxieme fois
-- a chaque classe, et chaque objet serait modifie deux fois.
if rawget(_G, MARQUE_DEJA_CHARGE) then
    return
end
_G[MARQUE_DEJA_CHARGE] = true


-- ============================================================================
-- LECTURE ET ECRITURE DES OBJETS DU JEU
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

--- Renvoie la valeur d'un champ numerique d'un objet.
---@param objet any Objet UE4SS
---@param champ string Nom du champ
---@return number|nil valeur La valeur, ou nil si le champ manque ou n'est pas un nombre
local function lire_champ_numerique(objet, champ)
    if not est_valide(objet) then
        return nil
    end

    local lecture_reussie, valeur = pcall(function()
        return objet[champ]
    end)
    if lecture_reussie and type(valeur) == "number" then
        return valeur
    end
    return nil
end

--- Met max_joueurs dans un champ de l'objet et l'ecrit dans le log.
---@param objet any Objet UE4SS
---@param champ string Nom du champ
---@param nom_dans_le_log string Nom de l'objet dans le log (ex : "CDO GameSession")
local function appliquer_max_joueurs(objet, champ, nom_dans_le_log)
    local ancienne_valeur = lire_champ_numerique(objet, champ)
    if ancienne_valeur == nil or ancienne_valeur == max_joueurs then
        return
    end

    local ecriture_reussie, erreur = pcall(function()
        objet[champ] = max_joueurs
    end)
    if not ecriture_reussie then
        log("Failed to write %s.%s: %s", nom_dans_le_log, champ, tostring(erreur))
        return
    end

    log("%s.%s: %d -> %d", nom_dans_le_log, champ, ancienne_valeur, max_joueurs)
end

--- Applique max_joueurs a tous les champs de limite d'un objet.
---@param objet any Objet UE4SS
---@param classe ClasseAModifier Classe de l'objet
---@param nom_dans_le_log string Nom de l'objet dans le log
local function modifier_objet(objet, classe, nom_dans_le_log)
    if not est_valide(objet) then
        return
    end
    for _, champ in ipairs(classe.champs) do
        appliquer_max_joueurs(objet, champ, nom_dans_le_log)
    end
end


-- ============================================================================
-- CDO
-- ============================================================================

--- Avertit si un champ du CDO est illisible ou n'est pas un nombre.
--- Ca arrive quand une mise a jour du jeu renomme ou change un champ.
---@param cdo any CDO de la classe
---@param classe ClasseAModifier
local function verifier_champs_du_cdo(cdo, classe)
    for _, champ in ipairs(classe.champs) do
        local cle_avertissement = classe.chemin_cdo .. "." .. champ
        local lecture_reussie, valeur = pcall(function()
            return cdo[champ]
        end)

        if not lecture_reussie then
            avertir_une_seule_fois(cle_avertissement .. "#err",
                "CDO %s.%s: read errored: %s", classe.nom, champ, tostring(valeur))
        elseif type(valeur) ~= "number" then
            avertir_une_seule_fois(cle_avertissement .. "#nan",
                "CDO %s.%s: non-numeric (type=%s)", classe.nom, champ, type(valeur))
        end
    end
end

--- Modifie le CDO de la classe, pour que les futurs objets heritent de la bonne limite.
---@param classe ClasseAModifier
local function modifier_cdo(classe)
    local recherche_reussie, cdo = pcall(function()
        return StaticFindObject(classe.chemin_cdo)
    end)

    if not recherche_reussie then
        avertir_une_seule_fois(classe.chemin_cdo .. "#err",
            "CDO %s: StaticFindObject errored: %s", classe.nom, tostring(cdo))
        return
    end

    if not est_valide(cdo) then
        avertir_une_seule_fois(classe.chemin_cdo .. "#missing",
            "CDO %s: not found at %s", classe.nom, classe.chemin_cdo)
        return
    end

    verifier_champs_du_cdo(cdo, classe)
    modifier_objet(cdo, classe, "CDO " .. classe.nom)
end


-- ============================================================================
-- OBJETS EXISTANTS ET NOUVEAUX OBJETS
-- ============================================================================

--- Modifie les objets de la classe qui existent deja.
--- A n'appeler qu'au demarrage : FindAllOf en cours de partie provoquait des plantages
--- (access violation) apres un passage du ramasse-miettes du jeu.
---@param classe ClasseAModifier
local function modifier_objets_existants(classe)
    local recherche_reussie, objets = pcall(function()
        return FindAllOf(classe.nom)
    end)
    if not recherche_reussie or objets == nil then
        return
    end

    for numero, objet in ipairs(objets) do
        local nom_dans_le_log = string.format("%s[%d]", classe.nom, numero)
        modifier_objet(objet, classe, nom_dans_le_log)
    end
end

--- Remodifie l'objet au prochain tick, une fois que le jeu a fini de le remplir.
---@param objet any Objet UE4SS
---@param classe ClasseAModifier
local function remodifier_au_tick_suivant(objet, classe)
    ExecuteInGameThread(function()
        pcall(function()
            modifier_objet(objet, classe, "Next tick " .. classe.nom)
        end)
    end)
end

--- Fonction appelee par UE4SS a chaque nouvel objet de la classe.
---@param nouvel_objet any Objet UE4SS qui vient d'etre cree
---@param classe ClasseAModifier
local function quand_nouvel_objet(nouvel_objet, classe)
    modifier_objet(nouvel_objet, classe, "New " .. classe.nom)
    if classe.remodifier_au_tick_suivant then
        remodifier_au_tick_suivant(nouvel_objet, classe)
    end
end

--- Demande a UE4SS de nous prevenir a chaque nouvel objet de la classe.
---@param classe ClasseAModifier
local function surveiller_nouveaux_objets(classe)
    local abonnement_reussi, erreur = pcall(function()
        NotifyOnNewObject(classe.chemin, function(nouvel_objet)
            quand_nouvel_objet(nouvel_objet, classe)
        end)
    end)
    if not abonnement_reussi then
        log("Failed to arm NotifyOnNewObject for %s: %s", classe.nom, tostring(erreur))
    end
end


-- ============================================================================
-- DEMARRAGE
-- ============================================================================

local function demarrer()
    -- On s'abonne d'abord, pour ne rater aucun objet cree pendant la suite.
    for _, classe in ipairs(CLASSES_A_MODIFIER) do
        surveiller_nouveaux_objets(classe)
    end

    for _, classe in ipairs(CLASSES_A_MODIFIER) do
        modifier_cdo(classe)
        modifier_objets_existants(classe)
    end

    log("Loaded. Target max players = %d", max_joueurs)
end

local function reessayer_les_cdo()
    for _, classe in ipairs(CLASSES_A_MODIFIER) do
        modifier_cdo(classe)
    end
end

ExecuteInGameThread(demarrer)

ExecuteWithDelay(DELAI_AVANT_NOUVEL_ESSAI_MS, function()
    ExecuteInGameThread(reessayer_les_cdo)
end)
