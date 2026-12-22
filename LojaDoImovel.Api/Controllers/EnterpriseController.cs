using LojaDoImovel.Application.Services.Interfaces;
using LojaDoImovel.Contracts.DTOs.Enterprise;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using System.Net;

namespace LojaDoImovel.Api.Controllers;

[ApiController]
[Route("api/[controller]")]
public class EnterpriseController : ControllerBase
{
    private readonly IEnterpriseService _enterpriseService;
    private readonly ILogger<EnterpriseController> _logger;

    public EnterpriseController(IEnterpriseService enterpriseService, ILogger<EnterpriseController> logger)
    {
        _enterpriseService = enterpriseService;
        _logger = logger;
    }

    /// <summary>
    /// Creates a new enterprise using the provided data.
    /// </summary>
    /// <param name="createEnterpriseDto">The data transfer object containing the information required to create a new enterprise. Cannot be null.</param>
    /// <returns>A task that represents the asynchronous operation. The task result contains an IActionResult indicating the
    /// outcome of the creation request: returns a 201 Created status if successful, or a 400 Bad Request status if the
    /// input data is invalid.</returns>
    [HttpPost]
    [Authorize(Roles = "userapproved")]
    public async Task<IActionResult> Post(CreateEnterpriseDto createEnterpriseDto)
    {
        _logger.LogInformation("Requisição para adicionar empreendimento recebida.");

        var result = await _enterpriseService.AddEnterpriseAsync(createEnterpriseDto);

        if (result == null)
        {
            _logger.LogWarning("Falha ao adicionar empreendimento. Dados inválidos ou operação não permitida.");
            return StatusCode((int)HttpStatusCode.BadRequest, "Não foi possível adicionar o empreendimento. Verifique os dados enviados.");
        }

        _logger.LogInformation("Empreendimento adicionado com sucesso. Id: {Id}", result.Id);
        return StatusCode((int)HttpStatusCode.Created, "Empreendimento adicionado com sucesso!");
    }

    /// <summary>
    /// Retrieves all active enterprises.
    /// </summary>
    /// <returns>A 200 OK response containing the list of active enterprises. The list is empty if there are none.</returns>
    [HttpGet]
    public async Task<IActionResult> GetAll()
    {
        _logger.LogInformation("Buscando todos os empreendimentos.");

        var result = await _enterpriseService.GetAllEnterpriseAsync();

        if (result == null)
        {
            _logger.LogWarning("Nenhum empreendimento encontrado.");
            return StatusCode((int)HttpStatusCode.NotFound, "Nenhum empreendimento encontrado.");
        }

        return StatusCode((int)HttpStatusCode.OK, result);
    }

    /// <summary>
    /// Retrieves the enterprise details for the specified enterprise identifier.
    /// </summary>
    /// <param name="idEnterprise">The unique identifier of the enterprise to retrieve. Must be a valid enterprise ID.</param>
    /// <returns>A 200 OK response containing the enterprise details if found; otherwise, a 404 Not Found response if no
    /// enterprise exists with the specified identifier.</returns>
    [HttpGet("id")]
    public async Task<IActionResult> GetById(int idEnterprise)
    {
        _logger.LogInformation("Buscando empreendimento {IdEnterprise}.", idEnterprise);

        var result = await _enterpriseService.GetEnterpriseByIdAsync(idEnterprise);

        if (result == null)
        {
            _logger.LogWarning("Empreendimento {IdEnterprise} não encontrado.", idEnterprise);
            return StatusCode((int)HttpStatusCode.NotFound, "Nenhum empreendimento encontrado.");
        }

        return StatusCode((int)HttpStatusCode.OK, result);
    }

    /// <summary>
    /// Retrieves an enterprise by its name.
    /// </summary>
    /// <remarks>This method returns a 404 Not Found status if no enterprise with the specified name
    /// exists.</remarks>
    /// <param name="name">The name of the enterprise to retrieve. Cannot be null or empty.</param>
    /// <returns>A 200 OK response containing the enterprise if found; otherwise, a 404 Not Found response.</returns>
    [HttpGet("name")]
    public async Task<IActionResult> GetByName(string name)
    {
        _logger.LogInformation("Buscando empreendimento com nome '{Name}'.", name);

        var result = await _enterpriseService.GetEnterpriseByNameAsync(name);

        if (result == null)
        {
            _logger.LogWarning("Empreendimento com nome '{Name}' não encontrado.", name);
            return StatusCode((int)HttpStatusCode.NotFound, "Nenhum empreendimento encontrado.");
        }

        return StatusCode((int)HttpStatusCode.OK, result);
    }

    /// <summary>
    /// Updates the details of an existing enterprise using the specified data transfer object.
    /// </summary>
    /// <param name="updateEnterpriseDto">An object containing the updated information for the enterprise. All required fields must be provided and valid.</param>
    /// <returns>A status code indicating the result of the update operation. Returns 204 (No Content) if the update is
    /// successful; otherwise, returns 400 (Bad Request) if the update could not be performed due to invalid data.</returns>
    [HttpPut]
    [Authorize(Roles = "userapproved")]
    public async Task<IActionResult> Put(UpdateEnterpriseDto updateEnterpriseDto)
    {
        _logger.LogInformation("Requisição para atualizar empreendimento {IdEnterprise} recebida.", updateEnterpriseDto.Id);

        var result = await _enterpriseService.UpdateEnterpriseAsync(updateEnterpriseDto);

        if (result == null)
        {
            _logger.LogWarning("Falha ao atualizar empreendimento {IdEnterprise}. Dados inválidos ou operação não permitida.", updateEnterpriseDto.Id);
            return StatusCode((int)HttpStatusCode.BadRequest, "Não foi possível atualizar o empreendimento. Verifique os dados enviados.");
        }

        _logger.LogInformation("Empreendimento {IdEnterprise} atualizado com sucesso.", updateEnterpriseDto.Id);
        return StatusCode((int)HttpStatusCode.NoContent, "Empreendimento atualizado com sucesso!");
    }

    /// <summary>
    /// Activates or deactivates the specified enterprise.
    /// </summary>
    /// <remarks>This action requires the caller to be authorized with the 'userapproved' role.</remarks>
    /// <param name="idEnterprise">The unique identifier of the enterprise whose status will be changed.</param>
    /// <param name="dto">An object containing the desired status: true to activate the enterprise, false to deactivate it. Cannot be null.</param>
    /// <returns>A 204 No Content response if the status was updated; a 400 Bad Request response if the request body is
    /// invalid; otherwise, a 404 Not Found response if no enterprise exists with the specified identifier.</returns>
    [HttpPatch("{idEnterprise:int}/status")]
    [Authorize(Roles = "userapproved")]
    public async Task<IActionResult> UpdateStatus(int idEnterprise, UpdateEnterpriseStatusDto dto)
    {
        var updated = await _enterpriseService.UpdateEnterpriseStatusAsync(idEnterprise, dto.IsActive);

        if (!updated)
            return NotFound("Nenhum empreendimento encontrado.");

        return NoContent();
    }

    /// <summary>
    /// Retrieves all deactivated enterprises.
    /// </summary>
    /// <remarks>This action requires the caller to be authorized with the 'userapproved' role.</remarks>
    /// <returns>A 200 OK response containing the list of deactivated enterprises. The list is empty if there are none.</returns>
    [HttpGet("unactivated")]
    [Authorize(Roles = "userapproved")]
    public async Task<IActionResult> GetUnactivatedEnterprises()
    {
        _logger.LogInformation("Requisição para buscar empreendimentos desativados recebida.");

        var enterprises = await _enterpriseService.GetAllUnactivatedEnterprisesAsync();
        return Ok(enterprises);
    }
}

