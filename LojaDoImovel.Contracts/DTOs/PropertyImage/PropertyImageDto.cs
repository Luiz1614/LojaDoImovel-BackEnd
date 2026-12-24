using System.ComponentModel.DataAnnotations;

namespace LojaDoImovel.Contracts.DTOs.PropertyImageDtos;

public class PropertyImageDto
{
    public int PropertyId { get; set; }

    [Required]
    [RegularExpression(@"^/uploads/[0-9a-fA-F-]{36}\.(jpg|jpeg|png|webp)$",ErrorMessage = "Caminho de imagem inválido.")]
    public string ImagePath { get; set; }

    public bool IsMain { get; set; }
    public int DisplayOrder { get; set; }
}
